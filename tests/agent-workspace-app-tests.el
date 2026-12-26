;;; agent-workspace-app-tests.el --- Tests for Agent workspace: app  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-app.el, stage.el, issues.el and look.el: the crew's
;; app. Its layout (the issues on the left, the stage: one pane open, the
;; others a bar each), selecting and folding, the crew changing, an agent's
;; canvas and panels as tabs in its pane (v, V, a click, its badge), the issue
;; list from bd's answers, its tally elsewhere, tiling leaving its frame alone;
;; opening, leaving and closing it in real persp-mode workspaces, its stand-in
;; agents (tests/stand-in.el) exiting with no process left.
;; run.sh: slow (~60 s in a full run: stand-in sessions, persp-mode).

;;; Code:

(require 'agent-workspace-test-helper)

;; Required by the test that needs it, when it's there: not to compile.
(declare-function nerd-icons-codicon "nerd-icons")

(require 'persp-mode)

;; Git as git is, not as your ~/.gitconfig has it (hooks, signing...).
(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; The Beads panel's look: the issue list's types are drawn as it draws them.

;; ====== HELPERS ======

(defun agent-workspace-test-app--git (&rest args)
  (with-temp-buffer
    (unless (eql 0 (apply #'call-process "git" nil t nil args))
      (error "git %S: %s" args (buffer-string)))
    (string-trim (buffer-string))))

(defun agent-workspace-test-app--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awa/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (agent-workspace-test-app--git "init" "-q" "-b" "main")
      (write-region "hello\n" nil "README")
      (agent-workspace-test-app--git "add" "README")
      (agent-workspace-test-app--git "-c" "user.name=Test" "-c" "user.email=test@example.com" "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defmacro agent-workspace-test-app (name &rest body)
  "BODY in a new project NAME (`project'), a frame 160x40, no app or crew
before or after; agents' sessions plain buffers (no agent runs), at the
desk; bd not run (`issues': what it answers, plists of bd's JSON)."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-app--project ,name))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace-new-asked nil)
            ;; The stage's layout, the minimap off (the minimap's tests have it).
            (agent-workspace-minimap nil))
       (ignore agent-workspace-new-asked)
       (agent-workspace-test-frame-size 220 40)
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
                 ((symbol-function 'agent-workspace--issues-refresh) #'ignore))
         (unwind-protect (progn ,@body)
           (dolist (project (hash-table-keys agent-workspace--apps))
             (agent-workspace--close-app project))
           (agent-workspace-close-all)
           (set-frame-parameter nil 'agent-workspace nil))))))

(defun agent-workspace-test-app--windows ()
  "The frame's windows but the Activity panel's: (BUFFER-NAME WIDTH HEIGHT)."
  (mapcar (lambda (w) (list (buffer-name (window-buffer w)) (window-total-width w) (window-total-height w)))
          (seq-remove (lambda (w) (window-parameter w 'agent-workspace-room))
                      (window-list nil 'nomini (frame-first-window)))))

(defun agent-workspace-test-app--height ()
  "The frame's windows' height, in rows."
  (window-total-height (frame-root-window)))

(defun agent-workspace-test-app--crew (&rest specs)
  "Agents made from SPECS ((NAME ROLE)...): the agents."
  (mapcar (lambda (spec) (agent-workspace-create :role (cadr spec) :name (car spec)))
          specs))

(defun agent-workspace-test-app--fastest (function &optional times)
  "The seconds FUNCTION takes, the fastest of TIMES (5) calls, no garbage
collected during them: the code's time, not a busy machine's (the other
test files running beside it, a collection that falls in it)."
  (let ((gc-cons-threshold most-positive-fixnum))
    (garbage-collect)
    (cl-loop repeat (or times 5)
             minimize (let ((start (float-time)))
                        (funcall function)
                        (- (float-time) start)))))

;; ====== THE LAYOUT ======

(ert-deftest agent-workspace-app/the-crew-by-role ()
  "The crew by role (`agent-workspace-agents-by-role'): its agents in its
roles' order, those of a role as they were made, the current project's
by default; the same as they work.  No crew: none."
  (agent-workspace-test-app "by-role"
    (pcase-let* ((`(,rex ,ada ,sam ,ken) (agent-workspace-test-app--crew '("rex" "reviewer") '("ada" "builder")
                                                                         '("sam" "investigator") '("ken" "builder")))
                 (roles (mapcar #'car (agent-workspace-roles project)))
                 (by-role (agent-workspace-agents-by-role project)))
      (should (equal by-role (seq-sort-by (lambda (agent) (cl-position (agent-workspace-agent-role agent) roles
                                                                       :test #'equal))
                                          #'< (list rex ada sam ken))))
      (should (< (cl-position ada by-role) (cl-position ken by-role)))
      (should (equal (agent-workspace-agents-by-role) by-role))
      (setf (agent-workspace-agent-state ken) 'working
            (agent-workspace-agent-state ada) 'hand)
      (should (equal (agent-workspace-agents-by-role project) by-role))
      (should-not (agent-workspace-agents-by-role (agent-workspace-test-app--project "by-role-none"))))))

(ert-deftest agent-workspace-app/sizes ()
  "A stack's rows: every pane folded to a row but the open one, which takes
the rest; not enough rows to open it: all folded."
  (should (equal (agent-workspace--sizes '(a b c) 'b 20) '((a . 1) (b . 18) (c . 1))))
  (should (equal (agent-workspace--sizes '(a b c) nil 20) '((a . 1) (b . 1) (c . 1))))
  (should (equal (agent-workspace--sizes '(a b c) 'b 7) '((a . 1) (b . 1) (c . 1))))
  (should (equal (agent-workspace--sizes '(a b c) 'b 8) '((a . 1) (b . 6) (c . 1)))))

(ert-deftest agent-workspace-app/the-open-pane-stays-where-you-read ()
  "ada's pane read back in (its cursor mid-way): the stage tiled again
\(another agent restarted, an open pane's side changed) or the app laid
out again (a popup closed): her session where it was; following its end, it
still follows it; a pane opened now at its end (doom-pbk.157: sent to its
end each time)."
  (agent-workspace-test-app "read-back"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
      (dolist (agent (list ada ken))
        (with-current-buffer (agent-workspace-agent-buffer agent)
          (dotimes (i 200) (insert (format "%s line %d\n" (agent-workspace-agent-name agent) i)))))
      (let ((app (agent-workspace-open t)))
        (agent-workspace-select ada t)
        (cl-flet ((window () (get-buffer-window (agent-workspace-agent-buffer ada)))
                  (at (line) (with-current-buffer (agent-workspace-agent-buffer ada)
                               (save-excursion (goto-char (point-min)) (forward-line line) (point)))))
          (should (= (window-point (window)) (with-current-buffer (agent-workspace-agent-buffer ada) (point-max))))
          (set-window-start (window) (at 60))
          (set-window-point (window) (at 70))
          (dolist (step (list (lambda () (cl-letf (((symbol-function 'yes-or-no-p) #'always)
                                                   ((symbol-function 'y-or-n-p) #'always))
                                           (agent-workspace-restart ken)))
                              (lambda () (agent-workspace--retile app))
                              (lambda () (agent-workspace-layout app))))
            (funcall step)
            (should (window-live-p (window)))
            (should (= (window-point (window)) (at 70)))
            (should (= (window-start (window)) (at 60))))
          ;; At its end: still at it, past what came meanwhile.
          (set-window-point (window) (with-current-buffer (agent-workspace-agent-buffer ada) (point-max)))
          (with-current-buffer (agent-workspace-agent-buffer ada) (goto-char (point-max)) (insert "more\n"))
          (agent-workspace--retile app)
          (should (= (window-point (window)) (with-current-buffer (agent-workspace-agent-buffer ada) (point-max))))
          ;; ken's, opened now: at its end.
          (with-current-buffer (agent-workspace-agent-buffer ken) (goto-char (point-min)))
          (agent-workspace-select ken t)
          (let ((window (get-buffer-window (agent-workspace-agent-buffer ken))))
            (should (= (window-point window) (with-current-buffer (agent-workspace-agent-buffer ken) (point-max))))))))))

(ert-deftest agent-workspace-app/c-on-an-issue ()
  "c on a ready issue: an agent for it (its role, id, title, type); on one
in progress or done: a plain new agent (doom-pbk.153: given that issue
too)."
  (agent-workspace-test-app "c-issue"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (with-current-buffer (agent-workspace--issues-buffer project)
      (setq agent-workspace--issues-data
            (agent-workspace--issues-parse
             project
             (list :all '(((id . "p-1") (title . "Ready one") (status . "open") (labels "build") (issue_type . "bug"))
                          ((id . "p-2") (title . "Doing") (status . "in_progress") (assignee . "ada") (labels "build")))
                   :ready '(((id . "p-1")))
                   :done '(((id . "p-3") (title . "Done today") (status . "closed") (labels "build"))))))
      (agent-workspace--issues-redraw project)
      (let ((made nil))
        (cl-letf (((symbol-function 'agent-workspace-new) (lambda (&rest args) (push args made) nil)))
          (dolist (title '("Ready one" "Doing" "Done today"))
            (goto-char (point-min))
            (should (search-forward title nil t))
            (agent-workspace-new-here)))
        (should (equal (mapcar (lambda (args) (seq-drop args 2)) (reverse made))
                       '(("p-1" "Ready one" "bug") (nil nil nil) (nil nil nil))))))))

(ert-deftest agent-workspace-app/a-pane-s-header-kept ()
  "An open pane's header line, made at every redisplay of its window: made
once, then kept (no role read again, under 0.1 ms a time) until its agent
changes, a tick, a redraw (doom-pbk.70)."
  (agent-workspace-test-app "header-kept"
    (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
      (agent-workspace-open t)
      (let ((pane (get-buffer-window (agent-workspace-agent-buffer ada)))
            (reads 0))
        (cl-letf* ((role (symbol-function 'agent-workspace-role))
                   ((symbol-function 'agent-workspace-role)
                    (lambda (&rest args) (cl-incf reads) (apply role args))))
          (with-selected-window pane
            (let ((first (agent-workspace--pane-header)))
              (should (> reads 0))
              (setq reads 0)
              (should (< (agent-workspace-test-app--fastest (lambda () (dotimes (_ 100) (agent-workspace--pane-header))))
                         0.01))
              (should (= reads 0))
              (should (eq (agent-workspace--pane-header) first))
              ;; Its agent changed: made again, saying it.
              (agent-workspace--set-state ada 'working)
              (let ((again (agent-workspace--pane-header)))
                (should (> reads 0))
                (should-not (eq again first))
                (should (string-search "· ⚙" (substring-no-properties again)))))))))))

(ert-deftest agent-workspace-app/lines-kept-as-agents-work ()
  "An open pane's header line kept as agents do something (their activity,
at each tool call), however many: made again as its own agent's context's
usage changes (at each tool call too), never another's; a bar drawn again
for its own agent's usage alone."
  (agent-workspace-test-app "lines-work"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
      (agent-workspace-open t)
      (let* ((open (agent-workspace--app-open (agent-workspace--app project)))
             (other (car (remq open (list ada ken))))
             (pane (get-buffer-window (agent-workspace-agent-buffer open)))
             (drawn nil))
        (should pane)
        (should (get-buffer-window (agent-workspace--bar-buffer other)))
        (cl-letf* ((draw (symbol-function 'agent-workspace--bar-draw))
                   ((symbol-function 'agent-workspace--bar-draw)
                    (lambda (window) (push (agent-workspace--window-agent window) drawn) (funcall draw window))))
          (with-selected-window pane
            (let ((first (agent-workspace--pane-header)))
              (agent-workspace--did open 'read '("a.el" . 1))
              (agent-workspace--did other 'edit '("b.el" . 2))
              (should (eq (agent-workspace--pane-header) first))
              (should-not drawn)
              ;; The other's usage: its bar alone.
              (agent-workspace--changed other 'usage)
              (should (equal drawn (list other)))
              (should (eq (agent-workspace--pane-header) first))
              ;; Its own agent's: its header alone.
              (setq drawn nil)
              (agent-workspace--changed open 'usage)
              (should-not drawn)
              (should-not (eq (agent-workspace--pane-header) first)))))))))

(ert-deftest agent-workspace-app/a-pane-s-header-reads-no-file ()
  "An open pane's header line, made in redisplay: no role file read there,
however old the roles read; a timer checks them after, once (doom-t52e:
each of its glyphs listed the role folders and read every file's time,
inside redisplay)."
  (agent-workspace-test-app "header-no-file"
    (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
      (agent-workspace-open t)
      (let ((pane (get-buffer-window (agent-workspace-agent-buffer ada)))
            (agent-workspace--roles-timers (make-hash-table :test #'equal))
            (listed 0) (timed 0))
        (setf (agent-workspace-agent-state ada) 'working)
        ;; Read a while ago.
        (agent-workspace-roles project)
        (setf (nth 3 (gethash project agent-workspace--roles-cache)) (- (float-time) 5))
        (cl-letf* ((role-files (symbol-function 'agent-workspace--role-files))
                   ((symbol-function 'agent-workspace--role-files)
                    (lambda (&rest args) (cl-incf listed) (apply role-files args)))
                   (attributes (symbol-function 'file-attributes))
                   ((symbol-function 'file-attributes)
                    (lambda (&rest args) (cl-incf timed) (apply attributes args))))
          (with-selected-window pane
            (agent-workspace--headers-stale)
            (should (string-search "⚙" (substring-no-properties (agent-workspace--pane-header)))))
          (should (= listed 0))
          (should (= timed 0))
          (should (agent-workspace-test-wait-for (lambda () (not (gethash project agent-workspace--roles-timers))) 2))
          (should (>= listed 1)))))))

(ert-deftest agent-workspace-app/role-files-checked-once-a-second ()
  "The app's role files checked once a second at most as its agents
change and as it's laid out again: an agent's state, issue or usage asks
whether the layout changed (its agents' order, from the roles' order);
a layout orders them and draws each bar.  A second on, checked again
\(doom-ijuj.6: each of these listed the role folders and read every
file's time)."
  (agent-workspace-test-app "roles-once"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "reviewer"))))
      (agent-workspace-open t)
      (let ((app (agent-workspace--app project))
            (checked 0)
            (aged (lambda () (setf (nth 3 (gethash project agent-workspace--roles-cache)) (- (float-time) 5)))))
        (funcall aged)
        (cl-letf* ((role-files (symbol-function 'agent-workspace--role-files))
                   ((symbol-function 'agent-workspace--role-files)
                    (lambda (&rest args) (cl-incf checked) (apply role-files args))))
          (setf (agent-workspace-agent-state ada) 'working
                (agent-workspace-agent-issue ada) "demo-a1b")
          (agent-workspace--changed ada 'state)
          (agent-workspace--changed ada 'issue)
          (agent-workspace--changed ken 'usage)
          (should (= checked 1))
          ;; Laid out, its stage sized again: within the second, not checked.
          (agent-workspace-layout app)
          (agent-workspace--retile app)
          (should (= checked 1))
          ;; A second on: a layout checks them once, its bars and its plan
          ;; with it.
          (funcall aged)
          (agent-workspace-layout app)
          (should (= checked 2))
          (funcall aged)
          (agent-workspace--retile app)
          (should (= checked 3)))))))

(ert-deftest agent-workspace-app/a-gap-between-a-line-s-parts ()
  "In a terminal a line's left part ends a column or more before its right
part starts (at WIDTH less its width and 2: the border's and the $'s
columns), however long the left is (doom-pbk.84)."
  (should-not (agent-workspace--graphic-p))
  (let* ((right "[Allow (y)] [Reject (C-c C-c)]")
         (width 80)
         (line (agent-workspace--at-right (concat "▸ ▌S sam · ! wants to run " (make-string 80 ?x)) right width))
         (at (next-single-property-change 0 'display line))
         (starts (- width (+ 2 (string-width right)))))
    (should at)
    (should (<= (string-width (substring line 0 at)) (1- starts)))))

(ert-deftest agent-workspace-app/tinted-to-the-last-column ()
  "In a terminal an agent's bar and its pane's header line end in a stretch
to the window's right edge, in its tint: the tint reaches the last column
\(doom-pbk.88)."
  (agent-workspace-test-app "tint-edge"
    (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
      (should-not (agent-workspace--graphic-p))
      (dolist (line (list (agent-workspace-line ada 80 nil t) (agent-workspace-line ada 80 t nil)))
        (let ((last (1- (length line))))
          (should (equal (get-text-property last 'display line) '(space :align-to right)))
          (should (seq-some (lambda (face) (and (consp face) (plist-get face :background)))
                            (let ((face (get-text-property last 'face line)))
                              (if (and (consp face) (keywordp (car face))) (list face) (ensure-list face))))))))))

(ert-deftest agent-workspace-app/a-bar-once-a-pane-keeps-its-tint ()
  "ada's pane open, then ken selected (her pane folded to its bar, in a
window that showed a pane): her bar's window has no display table of its
own, so her bar's tinted truncation glyph shows, as on a bar never open;
the hint's too (doom-pbk.161: the pane's, a plain space, won)."
  (agent-workspace-test-app "tint-kept"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
      (let ((app (agent-workspace-open t)))
        (agent-workspace-select ada t)
        (should (window-display-table (get-buffer-window (agent-workspace-agent-buffer ada))))
        (dolist (step (list (lambda () (agent-workspace-select ken t))
                            (lambda () (agent-workspace--retile app))
                            (lambda () (agent-workspace-layout app))))
          (funcall step)
          (dolist (window (window-list nil 'nomini))
            (when (or (buffer-local-value 'agent-workspace--bar-of (window-buffer window))
                      (eq (buffer-local-value 'major-mode (window-buffer window)) 'agent-workspace-hint-mode))
              (should-not (window-display-table window))))
          (should (get-buffer-window (agent-workspace--bar-buffer ada))))))))

(ert-deftest agent-workspace-app/help-groups-each-view-s-keys ()
  "? groups the keys of the view it's pressed in: its own under Here, each
with what it does there, and none that view hasn't; then the app's it
keeps, under the agent, hands and the app: gr and q with their meaning
there; what's off left out (doom-pbk.110, doom-pbk.206)."
  (let ((agent-workspace-outside-events nil)
        (agent-workspace-agents-talk nil)
        (case-fold-search nil))
    (cl-flet* ((line (rows)
                 (mapconcat (pcase-lambda (`(,keys ,label))
                              (format "%s %s" (mapconcat #'car keys "/") label))
                            rows " · "))
               ;; Here's rows, then the others': a line each.
               (help (map)
                 (let ((groups (agent-workspace--help-groups map)))
                   (should (seq-every-p (lambda (group) (member (car group) '("Here" "The agent" "Hands" "The app")))
                                        groups))
                   (list (line (cdr (assoc "Here" groups)))
                         (line (mapcan (lambda (group) (copy-sequence (cdr group)))
                                       (seq-remove (lambda (group) (equal (car group) "Here")) groups)))))))
      ;; The groups, in order; a row's keys with what they run.
      (let ((groups (agent-workspace--help-groups agent-workspace-issues-mode-map)))
        (should (equal (mapcar #'car groups) '("Here" "The agent" "Hands" "The app")))
        (should (member '((("j" . agent-workspace-issue-next) ("k" . agent-workspace-issue-previous))
                          "next / previous issue")
                        (cdr (assoc "Here" groups))))
        (should (member '((("RET" . agent-workspace-issue-open) ("l" . agent-workspace-issue-open)
                           ("o" . agent-workspace-issue-open))
                          "read the issue")
                        (cdr (assoc "Here" groups))))
        (should (equal (car (cdr (assoc "The agent" groups)))
                       '((("i" . agent-workspace-interrupt-here)) "interrupt")))
        (should (equal (line (cdr (assoc "Hands" groups))) "a next hand · A answer it"))
        (should (string-prefix-p (concat "c new agent or crew · b branches to merge · s the crew's pulse · "
                                         "1 the stage · m minimap")
                                 (line (cdr (assoc "The app" groups)))))
        (should-not (string-match-p "\\_<[R2] " (line (cdr (assoc "The app" groups)))))
        ;; ? itself: the menu it opens.
        (should-not (string-search "?" (line (mapcan (lambda (group) (copy-sequence (cdr group))) groups)))))
      ;; The minimap: its RET, o, d; no TAB.
      (pcase-let ((`(,here ,app) (help agent-workspace-minimap-mode-map)))
        (should (string-match-p "j/k next / previous agent" here))
        (should (string-match-p "RET select its agent" here))
        (should (string-match-p "o the file it's in" here))
        (should (string-match-p "d its changes (on a ⚠, both agents')" here))
        (should-not (string-match-p "TAB" (concat here app)))
        ;; d is the minimap's there, not the bar's.
        (should-not (string-match-p "d its changes" app))
        (should (string-match-p (regexp-quote "f + a letter: the agent with that initial") app))
        (should (string-match-p "gr lay the app out again" app)))
      ;; The bars: TAB.
      (should (string-match-p "TAB open / fold" (car (help agent-workspace-bar-mode-map))))
      ;; The pulse's pane: TAB folds it, gr reads it again.
      (let ((here (car (help agent-workspace-pulse-mode-map))))
        (should (string-match-p "TAB open / fold" here))
        (should (string-match-p "gr read it again" here)))
      ;; The issues: gr refreshes there.
      (pcase-let ((`(,here ,app) (help agent-workspace-issues-mode-map)))
        (should (string-match-p "RET/l/o read the issue" here))
        (should (string-match-p "t give it to an agent" here))
        (should (string-match-p "gr refresh" here))
        (should-not (string-match-p "gr" app))
        (should (eq (lookup-key agent-workspace-issues-mode-map (kbd "gr")) #'agent-workspace-issues-refresh)))
      ;; The issue reader: its own keys; o moves it, q closes it, not leave;
      ;; c, t, #, e, d its own, not the agent's.
      (pcase-let ((`(,here ,app) (help agent-workspace-reader-mode-map)))
        (dolist (row '("n/p next / previous issue" "l/r back / forward through the links"
                       "RET follow the link (on a heading, fold)" "TAB fold / open a section" "c comment on it"
                       "t give it to an agent" "# ask the lead about it" "e edit it" "d its branch's changes"
                       "gr refresh" "o below the list / in the stage's place" "q close it"))
          (should (string-search row here)))
        (should-not (string-match-p "q leave" app))
        (should-not (string-match-p "c new agent or crew" app))
        (should-not (string-match-p "\\_<r restart" app))
        (should (string-match-p "b branches to merge" app)))
      ;; The branches: q back to the stage, not leave.
      (pcase-let ((`(,here ,app) (help agent-workspace-branches-mode-map)))
        (should (string-match-p "q the stage again" here))
        (should (string-match-p "D delete it" here))
        (should-not (string-match-p "q leave" app)))
      ;; The Activity panel's feed and the inbox.
      (pcase-let ((`(,here ,app) (help agent-workspace-room-mode-map)))
        (should-not (string-match-p "\\_<[R2] " (concat here " " app)))
        (should (string-match-p "V full size / the stage" here))
        (should (string-match-p "RET its issue, or its agent's pane" here))
        (should (string-match-p "F filter" here))
        (should (string-match-p "i/a/# write" here))
        (should (string-match-p "x stop a thread" here)))
      (pcase-let ((`(,here ,app) (help agent-workspace-inbox-mode-map)))
        (should (string-match-p "M-k/M-j move it up / down" here))
        (should (string-match-p "q the Activity panel again" here))
        (should-not (string-match-p "c new agent" app)))
      ;; What's off: the inbox's P and E, T.
      (let ((all (string-join (help agent-workspace-bar-mode-map) " ")))
        (should-not (string-match-p "P pause events" all))
        (should-not (string-match-p "E the events waiting" all))
        (should-not (string-match-p "T may agents talk" all)))
      (let ((agent-workspace-agents-talk t))
        (let ((all (string-join (help agent-workspace-bar-mode-map) " ")))
          (should (string-match-p "P pause events" all))
          (should (string-match-p "T may agents talk" all))))
      ;; A key bound elsewhere shows there; a command without one doesn't.
      (let ((map (make-sparse-keymap)))
        (set-keymap-parent map agent-workspace-bar-mode-map)
        (define-key map (kbd "z") #'agent-workspace-go)
        (should (string-match-p "z its pane" (car (help map)))))
      ;; In an agent's session: its prefix map's.
      (should (string-match-p "]/\\[ next / previous agent"
                              (car (help agent-workspace-session-map))))
      ;; Z sleeps or wakes, s doesn't (doom-pbk.132).
      (let ((app (cadr (help agent-workspace-bar-mode-map))))
        (should (string-match-p "Z sleep / wake" app))
        (should-not (string-match-p "\\_<s sleep" app))))))

(ert-deftest agent-workspace-app/help-groups-the-app-s-commands ()
  "Each of the app's commands but ? (the menu itself) is named under the
agent, hands or the app; under Here, the views' own only (doom-pbk.206)."
  (cl-flet ((named (&rest titles)
              (apply #'append
                     (mapcar (lambda (title)
                               (apply #'append (mapcar (lambda (entry) (ensure-list (car entry)))
                                                       (cdr (assoc title agent-workspace--help-labels)))))
                             titles))))
    (should (seq-set-equal-p (named "The agent" "Hands" "The app")
                             (remq 'agent-workspace-help (agent-workspace-app-commands))))
    (should-not (seq-intersection (named "Here") (agent-workspace-app-commands)))))

(ert-deftest agent-workspace-app/keys-on-a-bar ()
  "On an agent's bar, from the keyboard: the bar's keys (j/k between agents,
TAB, RET) and the app's (c, i, K...) act, its line's map adding its clicks
over them, never in their place; a header line's line keeps its clicks
(doom-pbk.82)."
  (agent-workspace-test-app "bar-keys"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
      (agent-workspace-open t)
      (agent-workspace-select ada)
      (let ((bar (get-buffer-window (agent-workspace--bar-buffer ken))))
        (should bar)
        (with-selected-window bar
          (goto-char (+ (point-min) 4))
          (should (get-text-property (point) 'keymap))
          ;; The bar's own keys at its line, under its clicks (Evil's
          ;; states, or none).
          (should (memq agent-workspace-bar-mode-map (current-active-maps nil (point))))
          (should (eq (key-binding (kbd "j") nil nil (point)) #'agent-workspace-next))
          (should (eq (key-binding (kbd "k") nil nil (point)) #'agent-workspace-previous))
          (should (eq (key-binding (kbd "TAB") nil nil (point)) #'agent-workspace-toggle))
          (should (eq (key-binding (kbd "RET") nil nil (point)) #'agent-workspace-go))
          (should (eq (key-binding (kbd "K") nil nil (point)) (lookup-key agent-workspace-bar-mode-map (kbd "K"))))
          (should (lookup-key agent-workspace-bar-mode-map (kbd "K")))
          ;; Its clicks.
          (should (eq (key-binding [mouse-1] nil nil (point)) #'agent-workspace-line-click))
          ;; TAB on ken's bar: his pane opens.
          (call-interactively (key-binding (kbd "TAB") nil nil (point))))
        (should (get-buffer-window (agent-workspace-agent-buffer ken))))
      ;; A pane's header line: its clicks there.
      (with-selected-window (get-buffer-window (agent-workspace-agent-buffer ken))
        (let ((header (agent-workspace--pane-header)))
          (should (eq (lookup-key (get-text-property 3 'local-map header) [header-line mouse-1])
                      #'agent-workspace-line-click)))))))

(ert-deftest agent-workspace-app/no-tint-in-256-colours ()
  "In a 256-colour terminal, no agent's colour blended behind its bar, its
header or a raised hand's (they came out in wrong hues, dim text on them
unreadable); with more colours (24-bit, the GUI), tinted as before
\(doom-pbk.80)."
  (agent-workspace-test-app "colours"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
      (agent-workspace--raise-hand ken '(:kind question :title "Which one?"))
      (cl-flet ((backgrounds (text)
                  (let (found)
                    (dotimes (i (length text))
                      (let ((face (get-text-property i 'face text)))
                        (dolist (f (if (and (consp face) (keywordp (car face))) (list face) (ensure-list face)))
                          (when-let* (((consp f)) (bg (plist-get f :background)))
                            (cl-pushnew bg found :test #'equal)))))
                    found)))
        (cl-letf (((symbol-function 'display-color-cells) (lambda (&rest _) 256)))
          (should-not (backgrounds (agent-workspace-line ada 80 nil t)))
          (should-not (backgrounds (agent-workspace-line ada 80 t nil)))
          (should-not (backgrounds (agent-workspace-line ken 80 nil t))))
        (cl-letf (((symbol-function 'display-color-cells) (lambda (&rest _) 16777216)))
          (should (backgrounds (agent-workspace-line ada 80 nil t)))
          (should (backgrounds (agent-workspace-line ken 80 nil t))))))))

(ert-deftest agent-workspace-app/laid-out ()
  "The issues on the left (50 columns, full height); the stage beside them,
in role order: the selected agent's pane open (no
mode line or tab line, its line as its header line), the others a bar a row
high; its frame marked (tiling leaves it alone)."
  (agent-workspace-test-app "layout"
    (pcase-let ((`(,sam ,ada ,ken) (agent-workspace-test-app--crew '("sam" "investigator") '("ada" "builder") '("ken" "builder"))))
      (let ((app (agent-workspace-open t)))
        (should (equal (agent-workspace-test-app--windows)
                       `(("*issues · layout*" 50 ,(agent-workspace-test-app--height))
                         ("ada · builder" 170 ,(- (agent-workspace-test-app--height) 2)) (" *bar · ken · layout*" 170 1)
                         (" *bar · sam · layout*" 170 1))))
        (should (eq (agent-workspace--app-selected app) ada))
        (let ((pane (get-buffer-window (agent-workspace-agent-buffer ada))))
          (should (eq (window-parameter pane 'mode-line-format) 'none))
          (should (eq (window-parameter pane 'tab-line-format) 'none))
          (should (equal (window-parameter pane 'header-line-format) '(:eval (agent-workspace--pane-header))))
          (with-selected-window pane
            (should (string-match-p "\\`▾ ▌A ada · builder · ○ at the desk"
                                    (substring-no-properties (agent-workspace--pane-header))))))
        (should (equal (with-current-buffer (agent-workspace--bar-buffer sam) (buffer-string))
                       (substring-no-properties (agent-workspace-line sam 170 nil t))))
        (should (string-prefix-p "▸ ▌S sam · investigator · ○ at the desk"
                                 (with-current-buffer (agent-workspace--bar-buffer sam)
                                   (buffer-substring-no-properties (point-min) (point-max)))))
        ;; Its role, mode, branch glyph and the dots between readable on its
        ;; colour's tint, the same for every agent; a dot between its mode and
        ;; its branch.
        (dolist (agent (list sam ada))
          (let* ((line (agent-workspace-line agent 120))
                 (at (lambda (text) (ensure-list (get-text-property (string-search text line) 'face line)))))
            (should (memq 'agent-workspace-label (funcall at (agent-workspace-agent-role agent))))
            (should (memq 'agent-workspace-label (funcall at " · ")))
            (should (memq 'agent-workspace-label (funcall at "auto")))
            (should (string-match-p "auto · .+agent/" (substring-no-properties line)))
            (let ((glyph (1- (string-search "agent/" line))))
              (while (eq (aref line glyph) ?\s) (setq glyph (1- glyph)))
              (should (memq 'agent-workspace-label (ensure-list (get-text-property glyph 'face line)))))))
        (should (agent-workspace-frame-p))
        (ignore ken)))))

(ert-deftest agent-workspace-app/a-held-agent-s-line ()
  "Held behind main at rest: a ⚠ after its name, in the warning face, why
on hover, on its bar and its pane's header line, under 90 columns too; its
bar drawn again as it's held and as it's free, the ⚠ gone then."
  (agent-workspace-test-app "held-line"
    (pcase-let ((`(,sam ,ada) (agent-workspace-test-app--crew '("sam" "investigator") '("ada" "builder"))))
      (let ((why "stays on agent/sam, behind main: it holds commits main hasn't")
            (bar (lambda () (with-current-buffer (agent-workspace--bar-buffer sam) (buffer-string)))))
        (agent-workspace-open t)
        (should-not (string-search "⚠" (funcall bar)))
        (agent-workspace--held-set sam why)
        (should (string-prefix-p "▸ ▌S sam ⚠ · investigator · ○ at the desk" (funcall bar)))
        (dolist (line (list (agent-workspace-line sam 170 nil t) (agent-workspace-line sam 170 t nil)
                            (agent-workspace-line sam 60 nil t)))
          (should (string-match-p "\\`[▸▾] ▌S sam ⚠ · " (substring-no-properties line)))
          (let ((at (string-search "⚠" line)))
            (should (equal (get-text-property at 'help-echo line) why))
            (should (memq 'warning (ensure-list (get-text-property at 'face line))))))
        (should-not (string-search "⚠" (agent-workspace-line ada 170 t nil)))
        (agent-workspace--held-set sam nil)
        (should (string-prefix-p "▸ ▌S sam · investigator · ○ at the desk" (funcall bar)))))))

(ert-deftest agent-workspace-app/its-time-as-its-state ()
  "An agent's turn time on its line (its pane's header line, its bar) in its
state's words' face: the text's while it works or is at the desk, readable on
its colour's tint (shadow wasn't); its state's own (a raised hand's, done's);
dimmed while it isn't there to work."
  (let ((agent (agent-workspace--make-agent :name "ada" :role "builder" :colour "cyan" :issue "demo-1"
                                            :project "/tmp/awa-time/" :since (- (float-time) 250)))
        (agent-workspace-role-function #'agent-workspace--bare-role)
        ;; A text's faces but its tint's background (and gone home's strike).
        (faces (lambda (line at)
                 (let ((face (get-text-property at 'face line)))
                   (seq-remove (lambda (f) (and (consp f) (or (plist-member f :background) (plist-member f :strike-through))))
                               (if (keywordp (car-safe face)) (list face) (ensure-list face)))))))
    (pcase-dolist (`(,state . ,face) '((working) (desk) (hand . warning) (done . success) (stuck . error)
                                       (waking . shadow) (asleep . shadow) (home . shadow)))
      (setf (agent-workspace-agent-state agent) state
            (agent-workspace-agent-ask agent) (and (eq state 'hand) '(:kind permission :title "npm install")))
      (dolist (how '((t) (nil t)))
        (let* ((line (apply #'agent-workspace-line agent 120 how))
               (time (+ 3 (string-search " · 4m" line)))
               (words (string-search (substring-no-properties (agent-workspace-state-words agent)) line)))
          (should (equal (funcall faces line time) (funcall faces line words)))
          (should (equal (funcall faces line time) (ensure-list face))))))))

(ert-deftest agent-workspace-app/working-its-icon-and-issue ()
  "A working agent's line (its pane's header line, its bar): its role's icon,
then its issue, without \"working on\" (the icon says it works); on no
issue, its icon alone, its time's dot right after it.  Its sentences say
\"working on demo-1\", whatever its role."
  (let ((agent (agent-workspace--make-agent :name "ada" :role "builder" :colour "cyan" :state 'working
                                            :issue "demo-1" :project "/tmp/awa-its-icon/"
                                            :since (- (float-time) 250)))
        (agent-workspace-role-function
         (lambda (_project name) (list :name name :icon "md-cog" :glyph "⚙"))))
    (should-not (agent-workspace--graphic-p))
    (dolist (how '((t) (nil t)))
      (let ((line (substring-no-properties (apply #'agent-workspace-line agent 120 how))))
        (should (string-search "ada · builder · ⚙ demo-1 · 4m" line))
        (should-not (string-search "working" line))))
    (should (equal (agent-workspace-state-text agent) "working on demo-1"))
    (setf (agent-workspace-agent-issue agent) nil)
    (dolist (how '((t) (nil t)))
      (let ((line (substring-no-properties (apply #'agent-workspace-line agent 120 how))))
        (should (string-search "ada · builder · ⚙ · 4m" line))
        (should-not (string-search "working" line))))
    (should (equal (agent-workspace-state-text agent) "working"))))

(ert-deftest agent-workspace-app/its-context-used ()
  "An agent's context used on its line, first on its right side (before its
mode and model): a whole percentage in agent-shell's colour for it (green
under 60%, yellow from 60%, red from 85%), its tokens and cost on hover
(kept as it's made clickable, its colour in a header line); its pane's
header line and its bar alike, under 90 columns too. Nothing, no gap,
before its session says."
  (let* ((buffer (generate-new-buffer " *ada's session*"))
         (agent (agent-workspace--make-agent :name "ada" :role "builder" :colour "cyan" :state 'desk
                                             :project "/tmp/awa-usage/" :buffer buffer))
         (agent-workspace-role-function (lambda (_project name) (list :name name :model "opus")))
         (usage (lambda (used size)
                  (with-current-buffer buffer
                    (setq-local agent-shell--state
                                `((:usage . ((:context-used . ,used) (:context-size . ,size)
                                             (:input-tokens . 1200) (:output-tokens . 300)
                                             (:cost-amount . 0.42)))))))))
    (unwind-protect
        (let ((none (substring-no-properties (agent-workspace-line agent 120))))
          ;; None yet (no state, then nothing used): nothing, no gap.
          (should-not (string-search "%" none))
          (funcall usage 0 0)
          (should (equal (substring-no-properties (agent-workspace-line agent 120)) none))
          ;; 204k of 1m: 20%, first on its right side.
          (funcall usage 204000 1000000)
          (let* ((line (agent-workspace-line agent 120))
                 (at (string-search "20%" line)))
            (should (string-match-p "at the desk +20%  [^ ]" (substring-no-properties line)))
            (should (< at (string-search "opus" line)))
            (should (memq 'agent-shell-success (ensure-list (get-text-property at 'face line))))
            (let ((hover (get-text-property at 'help-echo line)))
              ;; agent-shell's words, in its order: "Context: 204k/1m
              ;; (20.4%)", its latest "Context: 20.4% (204k/1m)".
              (should (string-match-p "Context: .*204k/1m" hover))
              (should (string-search "20.4%" hover))
              (should (string-search "$0.42" hover)))
            ;; Made clickable, its hover kept; elsewhere the line's.
            (let ((clickable (agent-workspace--clickable line agent-workspace-line-map)))
              (should (equal (get-text-property at 'help-echo clickable) (get-text-property at 'help-echo line)))
              (should (string-prefix-p "Select this agent" (get-text-property 2 'help-echo clickable)))
              ;; In a header line: its % doubled, as itself (its colour).
              (let* ((header (agent-workspace--percent-escaped clickable))
                     (percent (+ at 2)))
                (should (equal (substring-no-properties header percent (+ percent 2)) "%%"))
                (should (memq 'agent-shell-success (ensure-list (get-text-property (1+ percent) 'face header))))
                (should (get-text-property (1+ percent) 'help-echo header)))))
          ;; Its bar, and under 90 columns.
          (should (string-search "20%" (agent-workspace-line agent 120 nil t)))
          (should (string-search "20%" (agent-workspace-line agent 80)))
          (should (string-search "20%" (agent-workspace-line agent 80 nil t)))
          ;; Its colours: agent-shell's levels.
          (pcase-dolist (`(,used . ,face) '((590000 . agent-shell-success) (599999 . agent-shell-success)
                                            (600000 . agent-shell-warning) (849999 . agent-shell-warning)
                                            (850000 . agent-shell-error) (1000000 . agent-shell-error)))
            (funcall usage used 1000000)
            (let* ((line (agent-workspace-line agent 120))
                   (text (format "%d%%" (/ used 10000))))
              (should (string-search text line))
              (should (memq face (ensure-list (get-text-property (string-search text line) 'face line)))))))
      (kill-buffer buffer))))

(ert-deftest agent-workspace-app/its-context-drawn-again ()
  "Its session's usage updates and its turn's end draw its line again (a
change said to the hooks), nothing else; not an old session's."
  (let* ((buffer (generate-new-buffer " *ada's session*"))
         (agent (agent-workspace--make-agent :name "ada" :role "builder" :colour "cyan" :buffer buffer))
         (on-event nil)
         (changed nil)
         (agent-workspace-change-functions (list (lambda (_agent what) (push what changed))))
         (agent-workspace--change-handlers nil))
    (unwind-protect
        (progn
          (cl-letf (((symbol-function 'agent-shell-subscribe-to)
                     (lambda (&rest args) (setq on-event (plist-get args :on-event)))))
            (agent-workspace--usage-watch agent buffer))
          (dolist (event '(usage-update tool-call-update agent-message-chunk turn-complete))
            (funcall on-event `((:event . ,event))))
          (should (equal changed '(usage usage)))
          (setq changed nil)
          (setf (agent-workspace-agent-buffer agent) (generate-new-buffer " *ada's next session*"))
          (funcall on-event '((:event . usage-update)))
          (should-not changed)
          (kill-buffer (agent-workspace-agent-buffer agent)))
      (kill-buffer buffer))))

(ert-deftest agent-workspace-app/selecting-and-folding ()
  "Selecting an agent opens its pane and folds the others, the issue list
kept; TAB folds it: every pane a bar, the hint below them."
  (agent-workspace-test-app "select"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
      (agent-workspace-open t)
      (agent-workspace-select ken t)
      (should (equal (agent-workspace-test-app--windows)
                     `(("*issues · select*" 50 ,(agent-workspace-test-app--height)) (" *bar · ada · select*" 170 1)
                       ("ken · builder" 170 ,(- (agent-workspace-test-app--height) 1)))))
      (should (eq (window-buffer) (agent-workspace-agent-buffer ken)))
      ;; Done becomes at the desk when selected.
      (setf (agent-workspace-agent-state ada) 'done)
      (with-current-buffer (agent-workspace--bar-buffer ada) (agent-workspace-go))
      (should (eq (agent-workspace-agent-state ada) 'desk))
      (should (eq (window-buffer) (agent-workspace-agent-buffer ada)))
      ;; ] (k on a bar): the previous agent, wrapping, the cursor in its pane.
      (with-current-buffer (agent-workspace-agent-buffer ada) (agent-workspace-previous))
      (should (eq (window-buffer) (agent-workspace-agent-buffer ken)))
      ;; TAB: folded.
      (agent-workspace-toggle)
      (should (equal (mapcar #'car (agent-workspace-test-app--windows))
                     '("*issues · select*" " *bar · ada · select*" " *bar · ken · select*" "*stage · select*")))
      (should (string-search "Every pane is folded" (with-current-buffer "*stage · select*" (buffer-string))))
      (should (eq (window-buffer) (agent-workspace--bar-buffer ken))))))

(defun agent-workspace-test-app--key (key &optional graphic)
  "KEY's command (`kbd' syntax) as typed in the selected window, its buffer
current; GRAPHIC: in a graphical frame (batch's is a terminal's)."
  (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) graphic)))
    (key-binding (kbd key))))

(defun agent-workspace-test-app--press (key window)
  "KEY typed in WINDOW (selected, its buffer current), in a graphical
frame: its command run there."
  (select-window window)
  (with-current-buffer (window-buffer window)
    (let ((command (agent-workspace-test-app--key key t)))
      (should command)
      (call-interactively command))))

(ert-deftest agent-workspace-app/m-brackets-and-m-backquote-anywhere ()
  "M-] and M-[ select the next and previous agent on the stage, from the
selected one, in its bars' order, wrapping, the cursor in its session: from
the issue list, a bar, a session.  M-` the one selected before, and again
back (doom-pbk.210)."
  (agent-workspace-test-app "stage-keys"
    (pcase-let ((`(,ada ,ken ,lin) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder")
                                                                   '("lin" "builder"))))
      (cl-flet ((session (agent) (agent-workspace-agent-buffer agent)))
        (agent-workspace-open t)
        (agent-workspace-select ada)
        ;; From the issue list: ada's next, ken.
        (agent-workspace-test-app--press "M-]" (get-buffer-window (agent-workspace--issues-buffer project)))
        (should (eq (window-buffer) (session ken)))
        ;; From ken's session: lin, then ada (wrapping).
        (agent-workspace-test-app--press "M-]" (selected-window))
        (should (eq (window-buffer) (session lin)))
        (agent-workspace-test-app--press "M-]" (selected-window))
        (should (eq (window-buffer) (session ada)))
        ;; M-[: lin (wrapping back).
        (agent-workspace-test-app--press "M-[" (selected-window))
        (should (eq (window-buffer) (session lin)))
        ;; From ada's bar, lin selected: lin's next, ada, not ada's (as j
        ;; there).
        (agent-workspace-test-app--press "M-]" (get-buffer-window (agent-workspace--bar-buffer ada)))
        (should (eq (window-buffer) (session ada)))
        ;; M-`: the one selected before, lin; again: ada.
        (agent-workspace-test-app--press "M-`" (selected-window))
        (should (eq (window-buffer) (session lin)))
        (should (eq (agent-workspace--app-selected (agent-workspace--app project)) lin))
        (agent-workspace-test-app--press "M-`" (selected-window))
        (should (eq (window-buffer) (session ada)))
        ;; From ken's bar too.
        (agent-workspace-test-app--press "M-`" (get-buffer-window (agent-workspace--bar-buffer ken)))
        (should (eq (window-buffer) (session lin)))
        ;; The one before forgotten: M-` goes nowhere, lin still selected.
        (agent-workspace-forget ada 'keep)
        (agent-workspace-test-app--press "M-`" (get-buffer-window (session lin)))
        (should (eq (window-buffer) (session lin)))
        (should (eq (agent-workspace--app-selected (agent-workspace--app project)) lin))))))

(ert-deftest agent-workspace-app/m-brackets-only-in-the-app-in-a-graphical-frame ()
  "In a terminal, M-] and M-[ aren't the app's (they start its escape
sequences), the session prefix's ] and [ are; M-` is.  Outside the app (a
popup in its frame, the app left, a session shown elsewhere) none of them
is; ? lists them where they are (doom-pbk.210)."
  (agent-workspace-test-app "stage-keys-where"
    (pcase-let ((`(,ada ,_ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
      (switch-to-buffer (get-buffer-create "mine"))
      (agent-workspace-open t)
      (agent-workspace-select ada t)
      (cl-flet ((app-rows (graphic)
                  (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) graphic)))
                    (cdr (assoc "The app" (agent-workspace--help-groups (agent-workspace--help-map)))))))
        ;; In ada's session, graphical: all three, ? listing them.
        (should (eq (agent-workspace-test-app--key "M-]" t) #'agent-workspace-stage-next))
        (should (eq (agent-workspace-test-app--key "M-[" t) #'agent-workspace-stage-previous))
        (should (eq (agent-workspace-test-app--key "M-`" t) #'agent-workspace-last))
        (should (member '((("M-]" . agent-workspace-stage-next) ("M-[" . agent-workspace-stage-previous))
                          "next / previous agent on the stage")
                        (app-rows t)))
        (should (member '((("M-`" . agent-workspace-last)) "the agent selected before") (app-rows t)))
        ;; In a terminal: M-` alone, the prefix's ] and [ still.
        (should-not (agent-workspace-test-app--key "M-]"))
        (should-not (agent-workspace-test-app--key "M-["))
        (should (eq (agent-workspace-test-app--key "M-`") #'agent-workspace-last))
        (should (eq (lookup-key agent-workspace-session-map "]") #'agent-workspace-next))
        (should (eq (lookup-key agent-workspace-session-map "[") #'agent-workspace-previous))
        (should-not (seq-find (lambda (row) (assoc "M-]" (car row))) (app-rows nil)))
        (should (member '((("M-`" . agent-workspace-last)) "the agent selected before") (app-rows nil)))
        ;; The issue list's ? too.
        (with-selected-window (get-buffer-window (agent-workspace--issues-buffer project))
          (should (member '((("M-`" . agent-workspace-last)) "the agent selected before") (app-rows t)))))
      ;; A popup in the app's frame: not the app's.
      (let ((popup (display-buffer-in-side-window (get-buffer "mine") '((side . bottom)))))
        (with-selected-window popup
          (should-not (agent-workspace-test-app--key "M-]" t))
          (should-not (eq (agent-workspace-test-app--key "M-`" t) #'agent-workspace-last)))
        (delete-window popup))
      ;; The app left: an agent's session shown there isn't in it.
      (agent-workspace-leave)
      (should (eq (window-buffer) (get-buffer "mine")))
      (should-not (agent-workspace-test-app--key "M-]" t))
      (switch-to-buffer (agent-workspace-agent-buffer ada))
      (should-not (agent-workspace-test-app--key "M-]" t))
      (should-not (eq (agent-workspace-test-app--key "M-`" t) #'agent-workspace-last)))))

(ert-deftest agent-workspace-app/the-crew-changing ()
  "A new agent: its pane opens, selected; one forgotten: gone from the stage;
a state changed: its bar drawn again."
  (agent-workspace-test-app "changing"
    (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
      (agent-workspace-open t)
      (let ((ken (agent-workspace-create :role "builder" :name "ken")))
        (should (equal (mapcar #'car (agent-workspace-test-app--windows))
                       '("*issues · changing*" " *bar · ada · changing*" "ken · builder")))
        (setf (agent-workspace-agent-state ada) 'working
              (agent-workspace-agent-since ada) (- (float-time) 125))
        (agent-workspace--changed ada 'state)
        (should (string-search "⚙ · 2m" (with-current-buffer (agent-workspace--bar-buffer ada) (buffer-string))))
        ;; Its time ticking, while the app's shown.
        (agent-workspace--tick)
        (should (timerp agent-workspace--timer))
        (agent-workspace-forget ken 'keep)
        (should (equal (mapcar #'car (agent-workspace-test-app--windows)) '("*issues · changing*" "ada · builder")))))))

(ert-deftest agent-workspace-app/x-forgets-an-agent ()
  "X on an agent: asked first (working: said so), then out of the crew, gone
from the stage, the next agent selected; the last one forgotten, the stage
empty. In its mouse-3 menu too, after Kill (doom-pbk.111)."
  (agent-workspace-test-app "forget"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder")))
                (asked nil))
      (dolist (map (list agent-workspace-bar-mode-map agent-workspace-minimap-mode-map
                         agent-workspace-issues-mode-map agent-workspace-branches-mode-map))
        (should (eq (lookup-key map (kbd "X")) #'agent-workspace-forget-here)))
      (agent-workspace-open t)
      (agent-workspace-select ada t)
      ;; Working, and you say no: still there.
      (setf (agent-workspace-agent-state ada) 'working)
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (prompt) (setq asked prompt) nil)))
        (with-current-buffer (agent-workspace--bar-buffer ada) (agent-workspace-forget-here)))
      (should (equal asked "ada is working: forget it anyway (out of the crew)? "))
      (should (memq ada (agent-workspace-agents project)))
      (setf (agent-workspace-agent-state ada) 'desk)
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (prompt) (setq asked prompt) t))
                ((symbol-function 'agent-workspace-worktree-fate) (lambda (&rest _) 'keep)))
        (with-current-buffer (agent-workspace--bar-buffer ada) (agent-workspace-forget-here))
        (should (equal asked "Forget ada (out of the crew)? "))
        (should-not (memq ada (agent-workspace-agents project)))
        (should (eq (agent-workspace--app-selected (agent-workspace--app project)) ken))
        (should (equal (mapcar #'car (agent-workspace-test-app--windows)) '("*issues · forget*" "ken · builder")))
        ;; The last one: the stage as for a new crew.
        (with-current-buffer (agent-workspace--bar-buffer ken) (agent-workspace-forget-here))
        (should-not (agent-workspace-agents project))
        (should (string-search "No agents yet" (with-current-buffer "*stage · forget*" (buffer-string))))))))

;; ====== MADE FOR ONE JOB ======

(defun agent-workspace-test-app--once (name maker &optional prompt)
  "The agent NAME, a tester made for one job by MAKER (nil: you)."
  (cl-letf (((symbol-function 'agent-workspace-send) #'ignore))
    (agent-workspace-create :role "tester" :name name :once t :maker maker
                            :prompt (or prompt "\n Reproduce demo-a1b\nthen say how"))))

(ert-deftest agent-workspace-app/made-for-one-job-marked ()
  "Made for one job: a mark after its name on its bar and its pane's header
line, wide or narrow, its nerd icon in the GUI, a glyph in a terminal; on
hover who made it (by its name now) and its job's first line.  In the
minimap, in the ↻'s place, in its colour, its │ in the others' column.
One to stay has none."
  (agent-workspace-test-app "once-mark"
    (pcase-let* ((`(,ken) (agent-workspace-test-app--crew '("ken" "builder")))
                 (ivy (agent-workspace-test-app--once "ivy" ken))
                 (sue (agent-workspace-test-app--once "sue" nil "look"))
                 (echo (lambda (text) (get-text-property (string-search "➀" text) 'help-echo text))))
      (dolist (width '(120 70))
        (dolist (open '(nil t))
          (let ((line (agent-workspace-line ivy width open (not open))))
            (should (string-search "ivy ➀ " (substring-no-properties line)))
            (should (equal (funcall echo line) "Made for one job by ken: Reproduce demo-a1b")))
          (should-not (string-search "➀" (agent-workspace-line ken width open (not open))))))
      (should (equal (funcall echo (agent-workspace-line sue 120)) "Made for one job by you: look"))
      (dolist (width '(80 33))
        (let ((lane (agent-workspace--minimap-lane ivy width))
              (other (agent-workspace--minimap-lane ken width)))
          (should (string-match-p "\\` ▌I . ➀ " (substring-no-properties lane)))
          (should (equal (funcall echo lane) "Made for one job by ken: Reproduce demo-a1b"))
          (should (equal (get-text-property (string-search "➀" lane) 'face lane) (agent-workspace--fg ivy)))
          (should (= (string-width (substring lane 0 (string-search "│" lane)))
                     (string-width (substring other 0 (string-search "│" other)))))))
      (cl-letf (((symbol-function 'agent-workspace--graphic-p) #'always)
                ((symbol-function 'agent-workspace--nerd) (lambda (name) (and name (format "<%s>" name)))))
        (should (string-search "nf-md-numeric_1_circle_outline" (agent-workspace-once-mark ivy))))
      (setf (agent-workspace-agent-name ken) "kim")
      (should (equal (funcall echo (agent-workspace-line ivy 120)) "Made for one job by kim: Reproduce demo-a1b")))))

(defvar agent-workspace-test-app--bd)

(ert-deftest agent-workspace-app/made-for-one-job-the-cursor-stays ()
  "An agent makes one for one job, and it leaves: what you had selected, its
pane open and your cursor in it stay, and so in the issue list.  Selected,
its leaving selects another.  One you made is selected."
  (agent-workspace-test-app "once-cursor"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder")))
                (forget (lambda (agent) (agent-workspace-forget agent 'keep))))
      (agent-workspace-open t)
      (let ((app (agent-workspace--app project))
            (session (agent-workspace-agent-buffer ken)))
        (with-current-buffer (agent-workspace--issues-buffer project)
          (setq agent-workspace--issues-data (agent-workspace--issues-parse project agent-workspace-test-app--bd))
          (agent-workspace--issues-redraw project))
        (with-current-buffer session
          (dotimes (i 200) (insert (format "line %d\n" i))))
        (agent-workspace-select ken t)
        (dolist (buffer (list session (agent-workspace--issues-buffer project)))
          (select-window (get-buffer-window buffer))
          (goto-char (/ (point-max) 2))
          (let* ((point (point))
                 (stays (lambda ()
                          (should (eq (agent-workspace--app-selected app) ken))
                          (should (eq (agent-workspace--app-open app) ken))
                          (should (eq (window-buffer (selected-window)) buffer))
                          (should (= (window-point (selected-window)) point))))
                 (ivy (agent-workspace-test-app--once "ivy" ada)))
            (funcall stays)
            (funcall forget ivy)
            (should-not (memq ivy (agent-workspace-agents project)))
            (funcall stays)))
        (let ((sue (agent-workspace-test-app--once "sue" nil)))
          (should (eq (agent-workspace--app-selected app) sue))
          (funcall forget sue)
          (should (memq (agent-workspace--app-selected app) (list ada ken))))))))

(ert-deftest agent-workspace-app/made-for-one-job-s-end-in-the-feed ()
  "Leaving, its result long: its first lines, folded; TAB shows it whole, each
line under the first, TAB again folds it, the cursor on it, the panel
open; RET too, its agent gone.  A short one isn't folded.  F offers it
still, its lines alone."
  (agent-workspace-test-app "once-feed"
    (pcase-let ((`(,ken) (agent-workspace-test-app--crew '("ken" "builder")))
                (agent-workspace--activity-pane-shown t))
      (agent-workspace-open t)
      (dolist (case '(("ivy" . "One.\nTwo.\n\nThree.\nFour.\nFive.") ("sue" . "Short.")))
        (let ((agent (agent-workspace-test-app--once (car case) ken)))
          (agent-workspace--once-put agent :done t)
          (agent-workspace--once-put agent :result (cdr case))
          (agent-workspace-forget agent 'keep)))
      (agent-workspace-activity-pane-open)
      (with-current-buffer (agent-workspace--room-buffer project)
        (let ((feed (lambda () (buffer-substring-no-properties (point-min) (point-max))))
              (indent (make-string agent-workspace--room-indent ?\s)))
          (should (string-search "ivy (tester)         made by ken for one job: Reproduce demo-a1b\n" (funcall feed)))
          (should (string-search "left the crew, its job done: One. Two. Three.  ▸ more (TAB)\n" (funcall feed)))
          (should (string-search "left the crew, its job done: Short.\n" (funcall feed)))
          (dolist (command (list #'agent-workspace-room-fold #'agent-workspace-room-open))
            (goto-char (point-min))
            (search-forward "its job done: One.")
            (funcall command)
            (should (string-search (concat "done: One.\n" indent "Two.\n" indent "\n" indent "Three.\n"
                                           indent "Four.\n" indent "Five.\n")
                                   (funcall feed)))
            (should (looking-at-p ".*its job done: One\\.$"))
            ;; From a line of it further down.
            (search-forward "Four.")
            (funcall command)
            (should (looking-at-p ".*its job done: One\\. Two\\. Three\\.  ▸"))
            (should-not (string-search "Four." (funcall feed))))
          (should (agent-workspace--activity-pane-open-p (agent-workspace--app project)))
          (should (equal (last (agent-workspace--room-filters project) 3)
                         '(("ken's" . "ken") ("sue's (left)" . "sue") ("ivy's (left)" . "ivy"))))
          (agent-workspace-room-filter "ivy")
          (should (string-search "One. Two. Three." (funcall feed)))
          (should-not (string-search "Short." (funcall feed))))))))

(ert-deftest agent-workspace-app/forget-in-the-mouse-3-menu ()
  (agent-workspace-test-app "forget-menu"
    (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder")))
                (menu nil))
      (agent-workspace-open t)
      (cl-letf (((symbol-function 'x-popup-menu) (lambda (_event items) (setq menu items) nil)))
        (agent-workspace-line-menu `(mouse-3 (,(get-buffer-window (agent-workspace-agent-buffer ada) t) 1 (0 . 0) 0))))
      (let ((items (cdr (cadr menu))))
        (should (equal (cadr (member '("Kill (gone home)" . agent-workspace-kill-here) items))
                       '("Forget (out of the crew)..." . agent-workspace-forget-here)))))))

(ert-deftest agent-workspace-app/no-agents-yet ()
  "Opened with no agent: nothing asked; the stage says how to make one, the
cursor in the issue list, where c makes one (doom-pbk.120)."
  (agent-workspace-test-app "empty"
    (let ((asked nil))
      (cl-letf (((symbol-function 'agent-workspace-new) (lambda (&rest _) (setq asked t))))
        (agent-workspace-open t)
        (should-not asked)
        (should (equal (mapcar #'car (agent-workspace-test-app--windows)) '("*issues · empty*" "*stage · empty*")))
        (let ((stage (with-current-buffer "*stage · empty*" (buffer-string))))
          (should (string-search "No agents yet" stage))
          (should (string-search "c: a new agent" stage)))
        (should (eq (window-buffer) (agent-workspace--issues-buffer project)))
        (should (eq (key-binding (kbd "c")) #'agent-workspace-new-here))))))

(ert-deftest agent-workspace-app/a-crew-json-of-no-agents-asks-nothing ()
  "A crew.json of no agents, or one that isn't a crew: the app opens empty,
nothing asked (doom-pbk.120)."
  (pcase-dolist (`(,name . ,json) '(("none" . "{\"version\": 2, \"agents\": []}\n")
                                    ("wrong" . "{\"version\": 2}\n")))
    (agent-workspace-test-app name
      (let ((asked nil)
            (file (expand-file-name ".agent-shell/agent-workspace/crew.json" project)))
        (make-directory (file-name-directory file) t)
        (write-region json nil file)
        (cl-letf (((symbol-function 'agent-workspace-new) (lambda (&rest _) (setq asked t))))
          (agent-workspace-open t))
        (should-not asked)
        (should-not (agent-workspace-agents project))
        (should (string-search "No agents yet"
                               (with-current-buffer (format "*stage · %s*" name) (buffer-string))))))))

(ert-deftest agent-workspace-app/leave-and-quit-without-workspaces ()
  "Without workspaces: q gives your windows back, the crew going on; Q
closes it: its agents exit, its buffers go, your windows back."
  (agent-workspace-test-app "here"
    (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
      (switch-to-buffer (get-buffer-create "mine"))
      (split-window-right)
      (agent-workspace-open t)
      (agent-workspace-leave)
      (should (equal (mapcar #'car (agent-workspace-test-app--windows)) '("mine" "mine")))
      (should-not (agent-workspace-frame-p))
      (should (agent-workspace-agents project))
      ;; Its tally, elsewhere: what needs you (nothing at the desk); a
      ;; click goes back.
      (should (equal (agent-workspace--tally-mode-line) ""))
      (setf (agent-workspace-agent-state ada) 'done)
      (should (string-match-p "✓1" (agent-workspace--tally-mode-line)))
      (should (equal (get-text-property 1 'help-echo (agent-workspace--tally-mode-line))
                     "crew · here: click to go there"))
      (agent-workspace-open t)
      (agent-workspace-quit)
      (should (equal (mapcar #'car (agent-workspace-test-app--windows)) '("mine" "mine")))
      (should-not (agent-workspace-agents project))
      (should (eq (agent-workspace-agent-state ada) 'home))
      (should-not (get-buffer "*issues · here*"))
      (should-not (get-buffer " *bar · ada · here*"))
      (should (equal (agent-workspace--tally-mode-line) "")))))

(ert-deftest agent-workspace-app/no-crew-here ()
  "Outside git: no app, the reason given to `agent-workspace-no-crew-function'."
  (let* ((dir (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "awa-nogit-") t)))
         (default-directory dir)
         (said nil)
         (agent-workspace-no-crew-function (lambda (d reason) (setq said (list d reason)))))
    ;; Not a project either: asked which, this folder answered.
    (cl-letf (((symbol-function 'agent-workspace--read-project) (lambda () dir)))
      (agent-workspace-open))
    (should (equal (car said) dir))
    (should (string-prefix-p "not a git repository" (cadr said)))))

(ert-deftest agent-workspace-app/a-file-shown-elsewhere ()
  "A file shown from the app (an agent's reply): where you came from once
the command showing it is over, the app left, the crew going on.  Shown
for a moment (a window excursion): the app stays, your windows kept for
q (doom-pbk.216)."
  (agent-workspace-test-app "elsewhere"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (switch-to-buffer (get-buffer-create "mine"))
    (agent-workspace-open t)
    (let ((file (find-file-noselect (expand-file-name "README" project)))
          (issues (agent-workspace--issues-buffer project)))
      (with-selected-window (get-buffer-window issues)
        (save-window-excursion (display-buffer file)))
      (agent-workspace-test-sleep 0.1)
      (should (agent-workspace-frame-p))
      (should (get-buffer-window issues))
      (should-not (get-buffer-window file))
      (select-window (get-buffer-window issues))
      (pop-to-buffer file)
      (should (agent-workspace-test-wait-for (lambda () (not (agent-workspace-frame-p)))))
      (should (eq (window-buffer) file))
      (should (get-buffer-window "mine"))
      (should-not (get-buffer-window issues))
      (should (agent-workspace-agents project)))))

(defvar +popup--display-buffer-alist)
(defvar +popup--old-display-buffer-alist)

;; ====== A % IN A HEADER OR MODE LINE ======

(ert-deftest agent-workspace-app/a-percent-keeps-its-face ()
  "A % in a header or mode line's text, doubled there (else it starts a
%-construct), keeps its face, hover and keys: the issue list's header (its
project's name, dimmed), the tally in other workspaces' mode lines (its
click). (A role's name can't have one: its file is left out.)"
  (should (equal-including-properties
           (agent-workspace--percent-escaped (concat "a " (propertize "20%" 'face 'error 'help-echo "used") " b%"))
           (concat "a " (propertize "20%%" 'face 'error 'help-echo "used") " b%%")))
  (agent-workspace-test-app "50%-off"
    (let ((default-directory project))
      (make-directory ".agent-workspace/roles" t)
      (write-region "---\ndescription: checks\n---\nCheck.\n" nil ".agent-workspace/roles/qa.md"))
    (let ((ken (agent-workspace-create :role "qa" :name "ken")))
      (agent-workspace-open t)
      (cl-flet ((both (text part prop value)
                  ;; Each % of PART in TEXT, doubled, has PROP's VALUE.
                  (let ((at (string-search part text)))
                    (should at)
                    (dotimes (i (length part))
                      (when (eq (aref part i) ?%)
                        (should (equal (get-text-property (+ at i) prop text) value)))))))
        (with-selected-window (agent-workspace-test-app--issues-window project)
          (both (agent-workspace--issues-header) "50%%-off" 'face 'shadow))
        ;; Its tally, elsewhere (its name said with another crew's): a
        ;; click goes back.
        (agent-workspace-leave t)
        (setf (agent-workspace-agent-state ken) 'hand)
        (let ((other (agent-workspace--make-app :project "/tmp/other-crew/")))
          (puthash "/tmp/other-crew/" other agent-workspace--apps)
          (cl-letf (((symbol-function 'agent-workspace-agents)
                     (let ((agents (symbol-function 'agent-workspace-agents)))
                       (lambda (&optional project)
                         (if (equal project "/tmp/other-crew/")
                             (list (agent-workspace--make-agent :name "zed" :state 'done))
                           (funcall agents project))))))
            (both (agent-workspace--tally-mode-line) "50%%-off" 'local-map agent-workspace-tally-map)
            (both (agent-workspace--tally-mode-line) "50%%-off" 'help-echo
                  "crew · 50%-off: click to go there"))
          (remhash "/tmp/other-crew/" agent-workspace--apps))))))

;; ====== A WINDOW NOT ITS OWN: A POPUP ======

(defun agent-workspace-test-app--relayouts ()
  "The app's layouts waiting (after a border dragged, a popup gone), run now
as their 0.2 s would: how many there were."
  (let ((timers (seq-filter (lambda (timer) (eq (timer--function timer) #'agent-workspace--relayout))
                            timer-list)))
    (dolist (timer timers)
      (cancel-timer timer)
      (apply (timer--function timer) (timer--args timer)))
    (length timers)))

(defun agent-workspace-test-app--issues-window (project)
  "PROJECT's issue list's window."
  (get-buffer-window (agent-workspace--issues-buffer project)))

(ert-deftest agent-workspace-app/a-window-not-its-own ()
  "A side window not the app's appearing (a popup) is no resize: nothing
laid out, it stays; laid out again (gr), the app keeps it, its own windows
in the room it leaves; a border dragged with it open still lays the app out
again, and it stays. Gone: its rows back to the app, laid out as before,
once."
  (agent-workspace-test-app "others"
    (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))
    (let* ((app (agent-workspace-open t))
           (laid-out (agent-workspace-test-app--windows))
           (other (get-buffer-create "*other*"))
           (window (display-buffer-in-side-window other '((side . bottom) (window-height . 10)))))
      (should-not (agent-workspace--own-window-p window app))
      (should (seq-every-p (lambda (w) (agent-workspace--own-window-p w app))
                           (remq window (window-list nil 'nomini))))
      ;; Emacs gave it the app's rows: not a border dragged.
      (agent-workspace--resized-h (selected-frame))
      (should (= (agent-workspace-test-app--relayouts) 0))
      (should-not (agent-workspace--app-resizes app))
      (should (eq (window-buffer window) other))
      ;; Laid out again: it's kept, the app above it.
      (agent-workspace-layout app)
      (should (window-live-p window))
      (should (eq (window-buffer window) other))
      (should (= (window-total-height window) 10))
      (should (equal (mapcar #'car (agent-workspace-test-app--windows))
                     '("*issues · others*" "ada · builder" " *bar · ken · others*" "*other*")))
      (should (= (window-total-width (agent-workspace-test-app--issues-window project)) 50))
      (should (= (window-total-height (agent-workspace-test-app--issues-window project)) (- (agent-workspace-test-app--height) 10)))
      ;; A border dragged with it open: laid out again, it stays.
      (window-resize (agent-workspace-test-app--issues-window project) 6 t)
      (agent-workspace--resized-h (selected-frame))
      (should (= (agent-workspace-test-app--relayouts) 1))
      (should (window-live-p window))
      (should (= (window-total-width (agent-workspace-test-app--issues-window project)) 50))
      ;; Gone: laid out as before it came, once.
      (delete-window window)
      (agent-workspace--resized-h (selected-frame))
      (should (= (agent-workspace-test-app--relayouts) 1))
      (should (equal (agent-workspace-test-app--windows) laid-out))
      (agent-workspace--resized-h (selected-frame))
      (should (= (agent-workspace-test-app--relayouts) 0)))))

;; ====== ITS BARS A ROW, WHATEVER RESIZED THEM ======

(defun agent-workspace-test-app--bars (project names)
  "The windows of NAMES' bars in PROJECT's app."
  (mapcar (lambda (name) (get-buffer-window (agent-workspace--bar-buffer (agent-workspace-agent name project))))
          names))

(defun agent-workspace-test-app--fitted (project names big)
  "NAMES' bars in PROJECT's app rounded up, then the app's hook run.
Rounded up as Emacs's resize by lines leaves them in a graphical frame (a
bar's least height, its line and its divider's pixel, rounded up to two
lines): two rows each, from the windows beside them. Then each a row
again, their rows given to BIG's window (a buffer: the open pane's
session, the hint), every other window as it was."
  (let ((bars (agent-workspace-test-app--bars project names))
        (big (get-buffer-window big)))
    ;; Each kept two rows while the next grows (else it takes one back).
    (dolist (bar bars)
      (window-resize bar (- 2 (window-total-height bar)))
      (window-preserve-size bar nil t))
    (dolist (bar bars)
      (window-preserve-size bar nil nil))
    (should (equal (mapcar #'window-total-height bars) (make-list (length bars) 2)))
    (let* ((stage (apply #'+ (mapcar #'window-total-height (cons big bars))))
           (others (seq-difference (window-list nil 'nomini) (cons big bars)))
           (before (mapcar #'window-total-height others)))
      (agent-workspace--resized-h (selected-frame))
      (should (equal (mapcar #'window-total-height bars) (make-list (length bars) 1)))
      (should (= (window-total-height big) (- stage (length bars))))
      (should (equal (mapcar #'window-total-height others) before)))))

(ert-deftest agent-workspace-app/its-bars-a-row-whatever-resized-them ()
  "Its bars grown by a resize it didn't make (Emacs's by lines rounds a
bar's least height up to two lines in a graphical frame; here grown as it
does it): each a row again at once, its rows the open pane's, the hint's
when every pane is folded, every other window as it was. A popup coming:
nothing laid out, and its hook run again changes nothing; going: laid out
once, as before it came; the frame resized: laid out once, or not after 3
layouts in 3 seconds, the bars a row all the same."
  (agent-workspace-test-app "rows"
    (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder") '("sam" "investigator"))
    (let* ((app (agent-workspace-open t))
           (laid-out (agent-workspace-test-app--windows))
           (session (agent-workspace-agent-buffer (agent-workspace-agent "ada" project)))
           (popup (display-buffer-in-side-window (get-buffer-create "*popup*")
                                                 '((side . bottom) (window-height . 6)))))
      ;; A popup came: a row each, nothing laid out; its hook again, nothing.
      (agent-workspace-test-app--fitted project '("ken" "sam") session)
      (should (= (window-total-height popup) 6))
      (should (= (agent-workspace-test-app--relayouts) 0))
      (let ((now (agent-workspace-test-app--windows)))
        (agent-workspace--resized-h (selected-frame))
        (should (= (agent-workspace-test-app--relayouts) 0))
        (should (equal (agent-workspace-test-app--windows) now)))
      ;; Gone: a row each at once, then laid out as before it came, once.
      (delete-window popup)
      (agent-workspace-test-app--fitted project '("ken" "sam") session)
      (should (= (agent-workspace-test-app--relayouts) 1))
      (should (equal (agent-workspace-test-app--windows) laid-out))
      ;; The frame resized (wider: batch's frame keeps its height, a higher one
      ;; read as the echo area grown): a row each at once, then laid out, once.
      (agent-workspace-test-frame-size 240 40)
      (agent-workspace-test-app--fitted project '("ken" "sam") session)
      (should (= (agent-workspace-test-app--relayouts) 1))
      (should (equal (mapcar #'window-total-height (agent-workspace-test-app--bars project '("ken" "sam"))) '(1 1)))
      ;; After 3 layouts in 3 seconds: taken as they are, a row each.
      (setf (agent-workspace--app-resizes app) (make-list 3 (float-time)))
      (agent-workspace-test-frame-size 220 40)
      (agent-workspace-test-app--fitted project '("ken" "sam") session)
      (should (= (agent-workspace-test-app--relayouts) 0))
      (setf (agent-workspace--app-resizes app) nil)
      ;; Every pane folded: the hint's rows.
      (with-selected-window (get-buffer-window session)
        (agent-workspace-toggle))
      (should-not (get-buffer-window session))
      (setq popup (display-buffer-in-side-window (get-buffer-create "*popup*")
                                                 '((side . bottom) (window-height . 6))))
      (agent-workspace-test-app--fitted project '("ada" "ken" "sam") (agent-workspace--hint-buffer project))
      (should (= (agent-workspace-test-app--relayouts) 0)))))

(ert-deftest agent-workspace-app/its-bars-a-row-in-a-graphical-frame ()
  "In a graphical frame with a bottom divider and `window-resize-pixelwise'
nil (Emacs's default), a popup at the frame's bottom coming and going and
the frame resized leave each bar a row, its line and its divider, the
open pane the pixels they give up. Run in a graphical Emacs: batch's
frame is a terminal's, a row a line, nothing rounded."
  (skip-unless (display-graphic-p))
  (agent-workspace-test-app "pixels"
    (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder") '("sam" "investigator"))
    (let ((window-resize-pixelwise nil)
          (divider (frame-parameter nil 'bottom-divider-width))
          (popup nil))
      (set-frame-parameter nil 'bottom-divider-width 1)
      (unwind-protect
          (let* ((app (agent-workspace-open t))
                 (row (1+ (frame-char-height)))
                 (session (agent-workspace-agent-buffer (agent-workspace-agent "ada" project)))
                 (bars (lambda ()
                         (mapcar #'window-pixel-height (agent-workspace-test-app--bars project '("ken" "sam")))))
                 (fitted (lambda ()
                           (let ((pane (window-pixel-height (get-buffer-window session)))
                                 (given (- (apply #'+ (funcall bars)) (* 2 row))))
                             (agent-workspace--resized-h (selected-frame))
                             (should (equal (funcall bars) (list row row)))
                             (should (= (window-pixel-height (get-buffer-window session)) (+ pane given)))))))
            (ignore app)
            (should (equal (funcall bars) (list row row)))
            ;; A popup came: Emacs rounded them up, making room for it; a row again.
            (setq popup (display-buffer-in-side-window (get-buffer-create "*popup*")
                                                       '((side . bottom) (window-height . 6))))
            (should (> (apply #'max (funcall bars)) row))
            (funcall fitted)
            (should (= (agent-workspace-test-app--relayouts) 0))
            ;; Gone, the frame resized: a row at once, and after the layout.
            (delete-window popup)
            (funcall fitted)
            (should (= (agent-workspace-test-app--relayouts) 1))
            (should (equal (funcall bars) (list row row)))
            (agent-workspace-test-frame-size 220 46)
            (funcall fitted)
            (should (= (agent-workspace-test-app--relayouts) 1))
            (should (equal (funcall bars) (list row row))))
        (set-frame-parameter nil 'bottom-divider-width divider)))))

(ert-deftest agent-workspace-app/help-opens-its-menu-across-the-bottom ()
  "? in the issue list, and in the minimap, opens the menu of its keys
across the bottom of the app's frame, its full width, the groups side by
side; its key runs there (the minimap's d, not the bar's); q closes it, its
rows given back, the app laid out as it was, once (doom-pbk.206)."
  (agent-workspace-test-app "menu"
    (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))
    (let ((agent-workspace-minimap t)
          (transient-display-buffer-action '(display-buffer-below-selected))
          (diffs 0))
      (agent-workspace-open t)
      (let ((laid-out (agent-workspace-test-app--windows)))
        (dolist (buffer (list (agent-workspace--issues-buffer project) (agent-workspace--minimap-buffer project)))
          (select-window (get-buffer-window buffer))
          (execute-kbd-macro "?")
          (let ((menu (get-buffer-window " *transient*")))
            (should (window-live-p menu))
            (should (= (window-total-width menu) (window-total-width (frame-root-window))))
            (should (window-at-side-p menu 'bottom))
            (should (string-match-p "\\`Here +The agent +Hands +The app"
                                    (with-current-buffer " *transient*" (buffer-string))))
            ;; A popup came: nothing laid out.
            (agent-workspace--resized-h (selected-frame))
            (should (= (agent-workspace-test-app--relayouts) 0)))
          (execute-kbd-macro "q")
          (should-not (get-buffer-window " *transient*"))
          (should (eq (window-buffer (selected-window)) buffer))
          ;; Gone: the app laid out as before, once.
          (agent-workspace--resized-h (selected-frame))
          (should (= (agent-workspace-test-app--relayouts) 1))
          (should (equal (agent-workspace-test-app--windows) laid-out)))
        ;; In the minimap, its d: its lane's changes.
        (cl-letf (((symbol-function 'agent-workspace-minimap-diff) (lambda () (interactive) (cl-incf diffs)))
                  ((symbol-function 'agent-workspace-review-here) (lambda () (interactive) (error "The bar's d"))))
          (execute-kbd-macro "?d"))
        (should (= diffs 1))
        (should (eq (window-buffer (selected-window)) (agent-workspace--minimap-buffer project)))))))

(ert-deftest agent-workspace-app/a-drag-or-a-resize-laid-out-once-at-its-end ()
  "A border dragged (20 moves) or the frame widened (8 steps): one layout,
after the last change, for the final size: bars a row, the stage's
width; a layout while the minibuffer is open done once it closes
\(doom-pbk.68)."
  (agent-workspace-test-app "drag"
    (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder") '("sam" "investigator"))
    (agent-workspace-test-frame-size 142 40)
    (let ((app (agent-workspace-open t))
          (bars (lambda () (mapcar (lambda (name)
                                     (window-total-height (get-buffer-window (format " *bar · %s · drag*" name))))
                                   '("ken" "sam")))))
      (agent-workspace-layout app)
      ;; A drag: 20 moves of the issue list's border.
      (dotimes (_ 20)
        (ignore-errors (window-resize (agent-workspace-test-app--issues-window project) 1 t))
        (agent-workspace--resized-h (selected-frame)))
      (should (= (agent-workspace-test-app--relayouts) 1))
      (should (= (window-total-width (agent-workspace-test-app--issues-window project)) 50))
      (should (equal (funcall bars) '(1 1)))
      ;; The frame widened in 8 steps: one layout, the stage its width.
      (dolist (width '(150 160 170 180 190 200 205 210))
        (agent-workspace-test-frame-size width 40)
        (agent-workspace--resized-h (selected-frame)))
      (should (= (agent-workspace-test-app--relayouts) 1))
      (let ((pane (get-buffer-window (agent-workspace-agent-buffer (agent-workspace-agent "ada" project)))))
        (should (= (window-total-width pane) (- 210 50)))
        (should (= (window-left-column pane) 50)))
      (should (equal (funcall bars) '(1 1)))
      ;; While the minibuffer is open: done once it closes.
      (ignore-errors (window-resize (agent-workspace-test-app--issues-window project) 3 t))
      (agent-workspace--resized-h (selected-frame))
      (cl-letf (((symbol-function 'active-minibuffer-window) (lambda () (minibuffer-window))))
        (should (= (agent-workspace-test-app--relayouts) 1))
        (should (= (window-total-width (agent-workspace-test-app--issues-window project)) 53)))
      (should (= (agent-workspace-test-app--relayouts) 1))
      (should (= (window-total-width (agent-workspace-test-app--issues-window project)) 50)))))

(ert-deftest agent-workspace-app/the-issue-list-a-share-of-its-frame ()
  "The issue list as wide as `agent-workspace-issues-share' of its frame
\(0.35 by default: 65 columns of 186), `agent-workspace-issues-width' at
least, the stage 60 columns at least (the list 24 at least); another
share, its width; nil, `agent-workspace-issues-width'. The frame resized:
laid out again to its share (doom-pbk.202)."
  (agent-workspace-test-app "share"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (let* ((agent-workspace-issues-share (eval (car (get 'agent-workspace-issues-share 'standard-value)) t))
           (app (agent-workspace-open t))
           (widths (lambda (frame-width)
                     (agent-workspace-test-frame-size frame-width 40)
                     (agent-workspace-layout app)
                     (let ((stage (get-buffer-window (agent-workspace-agent-buffer
                                                      (agent-workspace-agent "ada" project)))))
                       (list (window-total-width (agent-workspace-test-app--issues-window project))
                             (window-total-width stage))))))
      (should (= agent-workspace-issues-share 0.35))
      ;; 35% of a wide frame; 50 in one under about 143 columns; the stage 60
      ;; in a narrow one, the list 24 at least.
      (should (equal (funcall widths 237) '(83 154)))
      (should (equal (funcall widths 220) '(77 143)))
      (should (equal (funcall widths 186) '(65 121)))
      (should (equal (funcall widths 160) '(56 104)))
      (should (equal (funcall widths 143) '(50 93)))
      (should (equal (funcall widths 140) '(50 90)))
      (should (equal (funcall widths 100) '(40 60)))
      (should (equal (funcall widths 80) '(24 56)))
      ;; Its least width wider: that, in a frame whose share is less.
      (let ((agent-workspace-issues-width 60))
        (should (equal (funcall widths 160) '(60 100)))
        (should (equal (funcall widths 237) '(83 154))))
      ;; Another share; none.
      (let ((agent-workspace-issues-share 0.4))
        (should (equal (funcall widths 237) '(95 142)))
        (should (equal (funcall widths 120) '(50 70))))
      (let ((agent-workspace-issues-share nil))
        (should (equal (funcall widths 237) '(50 187)))
        (should (equal (funcall widths 100) '(40 60))))
      ;; The frame resized: laid out again, the list its share of the new width.
      (funcall widths 160)
      (agent-workspace-test-frame-size 237 40)
      (agent-workspace--resized-h (selected-frame))
      (should (= (agent-workspace-test-app--relayouts) 1))
      (should (= (window-total-width (agent-workspace-test-app--issues-window project)) 83))
      (agent-workspace-test-frame-size 140 40)
      (agent-workspace--resized-h (selected-frame))
      (should (= (agent-workspace-test-app--relayouts) 1))
      (should (= (window-total-width (agent-workspace-test-app--issues-window project)) 50)))))

(declare-function +popup/quit-window "ui/popup/+hacks")

(ert-deftest agent-workspace-app/an-empty-crew-s-stage ()
  "An empty crew: the stage says there are no agents yet and that c makes
one. There, as in the app's other buffers, c makes one, q leaves, Q closes
and ? helps; j/k go nowhere, saying nothing."
  (agent-workspace-test-app "empty"
    (agent-workspace-open t)
    (let ((hint (get-buffer-window (agent-workspace--hint-buffer project))))
      (should (window-live-p hint))
      (with-selected-window hint
        (should (string-search "No agents yet" (buffer-string)))
        (should (string-search "c: a new agent" (buffer-string)))
        (should (eq (key-binding "c") #'agent-workspace-new-here))
        (should (eq (key-binding "q") #'agent-workspace-leave))
        (should (eq (key-binding "Q") #'agent-workspace-quit))
        (should (eq (key-binding "?") #'agent-workspace-help))
        (should (eq (key-binding "j") #'ignore))
        (should (eq (key-binding "k") #'ignore))))))

;; ====== ITS CANVAS AND PANELS ======

(defconst agent-workspace-test-app--panel
  ";;; -*- lexical-binding: t; -*-
(agent-ui-dashboard
 :version 1
 :ui (:type \"text\" :id \"t\" :text \"\")
 :every 60
 :fetch (lambda (panel) (agent-ui-dashboard-update panel \"t\" :text default-directory)))
"
  "A panel showing where it runs.")

(defun agent-workspace-test-app--panels (project &rest names)
  "Panels NAMES committed in PROJECT (before its agents' worktrees are made),
the project trusted."
  (let ((default-directory project))
    (make-directory ".agent-ui/dashboards" t)
    (dolist (name names)
      (write-region agent-workspace-test-app--panel nil (format ".agent-ui/dashboards/%s.el" name)))
    (agent-workspace-test-app--git "add" ".")
    (agent-workspace-test-app--git "-c" "user.name=Test" "-c" "user.email=test@example.com" "commit" "-q" "-m" "panels"))
  (agent-ui-trust-project project))

(defun agent-workspace-test-app--open-panel (agent name)
  "AGENT's panel NAME opened, as its request opens it: its canvas."
  (agent-ui-open-dashboard name (agent-workspace-agent-worktree agent) t))

(defun agent-workspace-test-app--canvas-show (agent element)
  "ELEMENT shown on AGENT's canvas, as its session shows it: the canvas."
  (let* ((session (agent-workspace-agent-buffer agent))
         (canvas (agent-ui-canvas (agent-ui-session-name session))))
    ;; Tied to its session as Agent UI ties an agent-shell session's.
    (with-current-buffer canvas (setq agent-ui--session-buffer session))
    (agent-ui-show element :canvas canvas)
    canvas))

(defun agent-workspace-test-app--other-canvas-show (agent part element)
  "ELEMENT shown on AGENT's other canvas PART (--canvas PART), as its session
shows it: the canvas."
  (let* ((session (agent-workspace-agent-buffer agent))
         (canvas (agent-ui-canvas (agent-ui-sub-canvas (agent-ui-session-name session) part))))
    ;; Tied to its session as Agent UI ties an agent-shell session's.
    (with-current-buffer canvas
      (setq agent-ui--session-buffer session
            agent-ui--canvas-part part))
    (agent-ui-show element :canvas canvas)
    canvas))

(ert-deftest agent-workspace-app/the-cursor-stays-in-its-buffer ()
  "The cursor in the open agent's canvas (answering a choice), the stage
tiled again (another agent restarted): still in the canvas, where it was,
the open agent first on the stage or second (doom-pbk.158: first, it
ended in her session, the canvas's keys typed into her prompt)."
  (agent-workspace-test-app "cursor-kept"
    (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))
    (let ((app (agent-workspace-open t)))
      (dolist (index '(0 1))
        (let* ((agents (agent-workspace--ordered project))
               (agent (nth index agents))
               (other (nth (- 1 index) agents))
               (canvas (agent-workspace-test-app--canvas-show agent '(:type "text" :id "q" :text "line one\nline two\nline three"))))
          (agent-workspace-select agent t)
          (agent-workspace--retile app)
          (let ((window (get-buffer-window canvas)))
            (should window)
            (select-window window)
            (goto-char (point-min))
            (forward-line 1)
            (let ((point (point)))
              (cl-letf (((symbol-function 'yes-or-no-p) #'always)
                        ((symbol-function 'y-or-n-p) #'always))
                (agent-workspace-restart other))
              (agent-workspace--retile app)
              (should (eq (window-buffer (selected-window)) canvas))
              (should (= (window-point (selected-window)) point)))))))))

(defun agent-workspace-test-app--header (window)
  "WINDOW's header line, as text (its :eval's, as redisplay has it: no
`format-mode-line' in batch)."
  (with-selected-window window
    (substring-no-properties
     (string-replace "%%" "%" (eval (cadr (window-parameter window 'header-line-format)) t)))))

(defun agent-workspace-test-app--side ()
  "The selected agent's Agent UI's first view's window."
  (agent-workspace--views-window (agent-workspace--app-selected (agent-workspace--here))))

(defun agent-workspace-test-app--views ()
  "The selected agent's Agent UI's views, in its pane: their buffers, in
order."
  (mapcar #'window-buffer (agent-workspace--views-windows (agent-workspace--app-selected (agent-workspace--here)))))

(defun agent-workspace-test-app--stage ()
  "The frame's windows but the room's, as names, the selected agent's views
as :views (in its pane, below its session)."
  (let ((views (agent-workspace--views-windows (agent-workspace--app-selected (agent-workspace--here))))
        names)
    (dolist (window (seq-remove (lambda (w) (window-parameter w 'agent-workspace-room))
                                (window-list nil 'nomini (frame-first-window))))
      (if (memq window views)
          (unless (eq (car names) :views) (push :views names))
        (push (buffer-name (window-buffer window)) names)))
    (nreverse names)))

(defmacro agent-workspace-test-app--in (window &rest body)
  "BODY in WINDOW, selected, its buffer current, as a key typed there (the
window it selects stays selected)."
  (declare (indent 1))
  `(progn (select-window ,window)
          (with-current-buffer (window-buffer ,window) ,@body)))

(defun agent-workspace-test-app--timers ()
  "The timers due run, not redisplay (in batch it resizes the frame)."
  (dotimes (_ 3) (accept-process-output nil 0.02)))

(ert-deftest agent-workspace-app/its-agent-ui-in-its-pane ()
  "An agent with a canvas and two panels: its Agent UI below its session in
its open pane, as in any session's pane (agent-ui-pane.el): every
view shown (its canvas first, then its panels), each a window with its
name on its bar, the bar under them; its header line counts its panels
(◫2), a bar of an agent with none says nothing. v goes to its first view,
then the next, wrapping. The stage still arranged: one pane open, the other
a row; Agent UI's own changes not taken for a border dragged."
  (agent-workspace-test-app "views"
    (let ((agent-ui-trust-file (agent-workspace-test-tmp-file "awa-views-trust.eld")))
      (agent-workspace-test-app--panels project "logs" "tests")
      (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
        (agent-workspace-open t)
        (agent-workspace-select ada)
        (let* ((canvas (agent-workspace-test-app--canvas-show ada '(:type "text" :id "hello" :text "Hello")))
               (logs (agent-workspace-test-app--open-panel ada "logs"))
               (tests (agent-workspace-test-app--open-panel ada "tests"))
               (pane (get-buffer-window (agent-workspace-agent-buffer ada))))
          (should (equal (agent-workspace-test-app--stage)
                         '("*issues · views*" "ada · builder" :views " *bar · ken · views*")))
          (should (seq-set-equal-p (agent-workspace-test-app--views) (list canvas logs tests)))
          (should (eq (car (agent-workspace-test-app--views)) canvas))
          (dolist (view (list canvas logs tests))
            (should (agent-ui-pane-window-p (get-buffer-window view))))
          ;; Below its session, in its pane.
          (dolist (window (agent-workspace--views-windows ada))
            (should (> (window-top-line window) (window-top-line pane))))
          (should (= (window-total-height (get-buffer-window (agent-workspace--bar-buffer ken))) 1))
          ;; Its badge, its panels counted; none on ken's bar.
          (should (string-search "◫2" (agent-workspace-test-app--header pane)))
          (should-not (string-search "◫" (with-current-buffer (agent-workspace--bar-buffer ken) (buffer-string))))
          ;; v and V in a view, not evil's visual state.
          (with-current-buffer canvas
            (should (eq (key-binding "v") #'agent-workspace-panels-here))
            (should (eq (key-binding "V") #'agent-workspace-full-here)))
          ;; v from the issue list: the cursor in its first view (its
          ;; canvas); v there: the next, each in turn.
          (with-current-buffer (agent-workspace--issues-buffer project)
            (agent-workspace-panels-here))
          (should (eq (window-buffer) canvas))
          (let ((visited (list (window-buffer))))
            (dotimes (_ 2)
              (agent-workspace-test-app--in (selected-window) (agent-workspace-panels-here))
              (should (agent-ui-pane-window-p (selected-window)))
              (push (window-buffer) visited))
            (should (seq-set-equal-p visited (list canvas logs tests))))
          ;; Agent UI's own change: the stage takes its sizes as laid out.
          (let ((app (agent-workspace--here)))
            (agent-ui--pane-fit-now)
            (should (equal (agent-workspace--app-sizes app) (agent-workspace--sizes-now (selected-frame)))))
          ;; Laid out again: the same.
          (agent-workspace-layout)
          (should (seq-set-equal-p (agent-workspace-test-app--views) (list canvas logs tests)))
          (should (equal (agent-workspace-test-app--stage)
                         '("*issues · views*" "ada · builder" :views " *bar · ken · views*"))))))))

(ert-deftest agent-workspace-app/its-agent-ui-full-size ()
  "V: its Agent UI takes its pane's whole room, its session keeping its last
lines, the cursor in it; V again: back to what its views need. Another agent
selected, it's back too; a raised hand gone to: back."
  (agent-workspace-test-app "full"
    (let ((agent-ui-trust-file (agent-workspace-test-tmp-file "awa-full-trust.eld")))
      (agent-workspace-test-app--panels project "logs")
      (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
        (agent-workspace-open t)
        (agent-workspace-select ada)
        (let* ((canvas (agent-workspace-test-app--canvas-show ada '(:type "text" :id "hello" :text "Hello")))
               (session (agent-workspace-agent-buffer ada))
               (logs (agent-workspace-test-app--open-panel ada "logs"))
               (session-height (lambda () (window-total-height (get-buffer-window session))))
               (shared (funcall session-height)))
          (ignore logs)
          (with-current-buffer (agent-workspace--issues-buffer project)
            (agent-workspace-full-here))
          (should (agent-ui-pane-window-p (selected-window)))
          (should (eq (window-buffer) canvas))
          (should (= (funcall session-height) agent-ui-pane-min-lines))
          (should (< (funcall session-height) shared))
          ;; V again: back.
          (agent-workspace-test-app--in (selected-window) (agent-workspace-full-here))
          (should (= (funcall session-height) shared))
          ;; Full size, then ken selected and ada again: back.
          (agent-workspace-test-app--in (selected-window) (agent-workspace-full-here))
          (should (= (funcall session-height) agent-ui-pane-min-lines))
          (agent-workspace-select ken)
          (agent-workspace-select ada)
          (should (= (funcall session-height) shared))
          ;; Full size, a raised hand gone to (a): back.
          (agent-workspace-test-app--in (agent-workspace-test-app--side) (agent-workspace-full-here))
          (should (= (funcall session-height) agent-ui-pane-min-lines))
          (setf (agent-workspace-agent-state ada) 'hand)
          (with-current-buffer (agent-workspace--issues-buffer project)
            (agent-workspace-next-hand))
          (should (= (funcall session-height) shared)))))))

(ert-deftest agent-workspace-app/its-agent-ui-without-a-mode-line ()
  "Its Agent UI's views on the stage: no mode line nor tab line, as its pane,
Agent UI's bar under them or their buffer's own (`agent-ui-pane-mode-line'):
attached, laid out again by Agent UI (a window change), after v, V and a view
new. The same views outside the app, its session in a window there: the mode
line Agent UI gives them."
  (dolist (own '(nil t))
    (agent-workspace-test-app (if own "bare-own" "bare")
      (let ((agent-ui-trust-file (agent-workspace-test-tmp-file "awa-bare-trust.eld"))
            (agent-ui-pane-mode-line own))
        (agent-workspace-test-app--panels project "logs" "tests")
        (pcase-let ((`(,ada ,_ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
          (agent-workspace-open t)
          (agent-workspace-select ada)
          (let* ((canvas (agent-workspace-test-app--canvas-show ada '(:type "text" :id "hello" :text "Hello")))
                 (logs (agent-workspace-test-app--open-panel ada "logs"))
                 (session (agent-workspace-agent-buffer ada))
                 (bare (lambda (windows)
                         (and windows
                              (seq-every-p (lambda (window)
                                             (and (eq (window-parameter window 'mode-line-format) 'none)
                                                  (eq (window-parameter window 'tab-line-format) 'none)))
                                           windows))))
                 (synced (lambda ()
                           (agent-ui--pane-sync-h (selected-frame))
                           (agent-workspace--views-windows ada))))
            ;; Attached, then laid out again by Agent UI.
            (should (seq-set-equal-p (agent-workspace-test-app--views) (list canvas logs)))
            (should (funcall bare (agent-workspace--views-windows ada)))
            (should (funcall bare (funcall synced)))
            ;; v: in its first view, then the next.
            (with-current-buffer (agent-workspace--issues-buffer project)
              (agent-workspace-panels-here))
            (should (funcall bare (funcall synced)))
            (agent-workspace-test-app--in (selected-window) (agent-workspace-panels-here))
            (should (funcall bare (funcall synced)))
            ;; V: full size, and back.
            (agent-workspace-test-app--in (selected-window) (agent-workspace-full-here))
            (should (funcall bare (agent-workspace--views-windows ada)))
            (should (funcall bare (funcall synced)))
            (agent-workspace-test-app--in (selected-window) (agent-workspace-full-here))
            (should (funcall bare (funcall synced)))
            ;; A view new.
            (let ((tests (agent-workspace-test-app--open-panel ada "tests")))
              (should (memq tests (agent-workspace-test-app--views))))
            (should (funcall bare (agent-workspace--views-windows ada)))
            (should (funcall bare (funcall synced)))
            ;; Outside the app: its session in a window, its views below it,
            ;; those at the bottom with a mode line.
            (agent-workspace-leave t)
            (delete-other-windows)
            (switch-to-buffer session)
            (agent-ui--pane-sync-h (selected-frame))
            (let ((cells (agent-ui-pane-cells (selected-frame) session)))
              (should (memq canvas (mapcar #'window-buffer cells)))
              (should (seq-some (lambda (window) (not (eq (window-parameter window 'mode-line-format) 'none)))
                                cells)))
            ;; The frame left plain, no view's window kept for the next app.
            (agent-ui-pane-detach (selected-frame))
            (delete-other-windows)))))))

(ert-deftest agent-workspace-app/its-other-canvases ()
  "An agent's other canvases (--canvas NAME) showing something: views of its
Agent UI after its canvas, before its panels, by name, each its name on its
bar; a question there takes no focus; v goes through them all. Answered,
the ask canvas emptied and killed: its view gone. Another agent's only
view, an ask canvas, killed (q): its Agent UI gone, its session alone in
its pane."
  (agent-workspace-test-app "others"
    (let ((agent-ui-trust-file (agent-workspace-test-tmp-file "awa-others-trust.eld")))
      (agent-workspace-test-app--panels project "logs")
      (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
        (agent-workspace-open t)
        (agent-workspace-select ada)
        (let* ((canvas (agent-workspace-test-app--canvas-show ada '(:type "text" :id "hello" :text "Hello")))
               (logs (agent-workspace-test-app--open-panel ada "logs"))
               (tests (agent-workspace-test-app--other-canvas-show ada "tests" '(:type "text" :id "t" :text "Tests")))
               (issues (get-buffer-window (agent-workspace--issues-buffer project))))
          (should (seq-set-equal-p (agent-workspace-test-app--views) (list canvas tests logs)))
          (should (equal (mapconcat (lambda (part) (if (stringp part) part ""))
                                    (window-parameter (get-buffer-window tests) 'header-line-format) "")
                         " tests"))
          ;; A question on ask: its view, before tests; the cursor stays.
          (select-window issues)
          (let ((ask (agent-workspace-test-app--other-canvas-show ada "ask" '(:type "confirm" :id "q1" :question "Push?"))))
            (should (seq-set-equal-p (agent-workspace-test-app--views) (list canvas ask tests logs)))
            (should-not (buffer-local-value 'agent-ui-focus-questions ask))
            (agent-workspace-test-due-timers)
            (should (eq (selected-window) issues))
            ;; v: each in turn.
            (select-window (agent-workspace-test-app--side))
            (let ((visited (list (window-buffer))))
              (dotimes (_ 3)
                (agent-workspace-test-app--in (selected-window) (agent-workspace-panels-here))
                (should (agent-ui-pane-window-p (selected-window)))
                (push (window-buffer) visited))
              (should (seq-set-equal-p visited (list canvas ask tests logs))))
            ;; Answered (its button's answer): the question leaves its canvas,
            ;; emptied it's killed, its view gone.
            (agent-ui-update "q1" '(:answered "proceed") :canvas ask)
            (agent-workspace-test-due-timers)
            (should-not (buffer-live-p ask))
            (should (seq-set-equal-p (agent-workspace-test-app--views) (list canvas tests logs)))))
        ;; ken's only view, an ask canvas: killed, its Agent UI gone, its
        ;; session alone in its pane.
        (agent-workspace-select ken)
        (let ((ask (agent-workspace-test-app--other-canvas-show ken "ask" '(:type "confirm" :id "q2" :question "Deploy?"))))
          (should (equal (agent-workspace-test-app--views) (list ask)))
          (agent-workspace-test-app--in (agent-workspace-test-app--side) (kill-current-buffer))
          (agent-workspace-test-due-timers)
          (should (equal (agent-workspace-test-app--stage)
                         '("*issues · others*" " *bar · ada · others*" "ken · builder"))))))))

(ert-deftest agent-workspace-app/panels-coming-and-going ()
  "A panel opened for the agent whose pane is open: its Agent UI comes, the
panel in it; for a folded one: its bar's badge only, the stage as it was.
Closed: gone from its pane and its badge. With nothing to show, v and V say
so. In a wide stage, still below its session."
  (agent-workspace-test-app "coming"
    (let ((agent-ui-trust-file (agent-workspace-test-tmp-file "awa-coming-trust.eld")))
      (agent-workspace-test-app--panels project "logs")
      (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
        (agent-workspace-open t)
        (agent-workspace-select ada)
        (should (equal (agent-workspace-test-app--stage) '("*issues · coming*" "ada · builder" " *bar · ken · coming*")))
        (with-current-buffer (agent-workspace--issues-buffer project)
          (should-error (agent-workspace-panels-here) :type 'user-error)
          (should-error (agent-workspace-full-here) :type 'user-error))
        (let ((logs (agent-workspace-test-app--open-panel ada "logs")))
          (should (equal (agent-workspace-test-app--stage) '("*issues · coming*" "ada · builder" :views " *bar · ken · coming*")))
          (should (equal (agent-workspace-test-app--views) (list logs)))
          ;; ken's: its bar says so, nothing else moves.
          (let ((theirs (agent-workspace-test-app--open-panel ken "logs")))
            (should (equal (agent-workspace-test-app--stage) '("*issues · coming*" "ada · builder" :views " *bar · ken · coming*")))
            (should (string-search "◫1" (with-current-buffer (agent-workspace--bar-buffer ken) (buffer-string))))
            (should-not (get-buffer-window theirs)))
          ;; Wide: below its session all the same.
          (agent-workspace-layout)
          (let ((pane (get-buffer-window (agent-workspace-agent-buffer ada)))
                (view (get-buffer-window logs)))
            (should (= (window-total-width (frame-root-window)) 220))
            (should (> (window-top-line view) (window-top-line pane))))
          ;; Closed: its Agent UI gone, its badge too.
          (kill-buffer logs)
          (agent-workspace-test-app--timers)
          (should (equal (agent-workspace-test-app--stage) '("*issues · coming*" "ada · builder" " *bar · ken · coming*")))
          (should-not (string-search "◫" (agent-workspace-test-app--header (get-buffer-window (agent-workspace-agent-buffer ada))))))))))

(ert-deftest agent-workspace-app/its-canvas-closed ()
  "q on an agent's canvas on the stage (it's killed): its view gone at once;
no view left, its session takes the whole pane, the cursor in it; with a
panel, the panel left, the cursor in it. Full size: its session back to its
share when nothing's left to show. Its canvas emptied (cleared, its last
element removed): the same. Never another buffer in its views' windows
\(Emacs's replacement for a killed buffer). Something new on it: back."
  (agent-workspace-test-app "closed"
    (let ((agent-ui-trust-file (agent-workspace-test-tmp-file "awa-closed-trust.eld")))
      (agent-workspace-test-app--panels project "logs")
      (pcase-let ((`(,ada ,_ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
        (agent-workspace-open t)
        (agent-workspace-select ada)
        ;; The batch frame its own size again (a wait gives it back, the
        ;; stage laid out again 0.2 s later), then laid out there.
        (accept-process-output nil 0.3)
        (agent-workspace-layout)
        (let ((session (agent-workspace-agent-buffer ada))
              (alone '("*issues · closed*" "ada · builder" " *bar · ken · closed*"))
              (with-views '("*issues · closed*" "ada · builder" :views " *bar · ken · closed*")))
          ;; q, no panel: its session alone, the cursor in it.
          (let ((canvas (agent-workspace-test-app--canvas-show ada '(:type "text" :id "a" :text "A"))))
            (should (equal (agent-workspace-test-app--views) (list canvas)))
            (agent-workspace-test-app--in (agent-workspace-test-app--side) (kill-current-buffer))
            (agent-workspace-test-app--timers)
            (should (equal (agent-workspace-test-app--stage) alone))
            (should (eq (window-buffer) session)))
          ;; Something new: back. Cleared, its last element removed: gone.
          (let ((canvas (agent-workspace-test-app--canvas-show ada '(:type "text" :id "b" :text "B"))))
            (should (equal (agent-workspace-test-app--stage) with-views))
            (agent-ui-clear :canvas canvas)
            (agent-workspace-test-app--timers)
            (should (equal (agent-workspace-test-app--stage) alone))
            (agent-workspace-test-app--canvas-show ada '(:type "text" :id "c" :text "C"))
            (should (equal (agent-workspace-test-app--views) (list canvas)))
            (agent-ui-remove "c" :canvas canvas)
            (agent-workspace-test-app--timers)
            (should (equal (agent-workspace-test-app--stage) alone)))
          ;; With a panel: q, the panel left, the cursor in it.
          (let* ((logs (agent-workspace-test-app--open-panel ada "logs"))
                 (canvas (agent-workspace-test-app--canvas-show ada '(:type "text" :id "d" :text "D"))))
            (should (seq-set-equal-p (agent-workspace-test-app--views) (list canvas logs)))
            (should (equal (agent-workspace-agent-tabs ada) (list canvas logs)))
            (agent-workspace-test-app--in (get-buffer-window canvas) (kill-current-buffer))
            (agent-workspace-test-app--timers)
            (should (equal (agent-workspace-test-app--stage) with-views))
            (should (equal (agent-workspace-test-app--views) (list logs)))
            (should (eq (window-buffer) logs))
            (should (equal (agent-workspace-agent-tabs ada) (list logs)))
            ;; Full size, its canvas closed: the panel still there, full size.
            (let ((canvas (agent-workspace-test-app--canvas-show ada '(:type "text" :id "e" :text "E"))))
              (with-current-buffer (agent-workspace--issues-buffer project)
                (agent-workspace-full-here))
              (should (= (window-total-height (get-buffer-window session)) agent-ui-pane-min-lines))
              (agent-workspace-test-app--in (get-buffer-window canvas) (kill-current-buffer))
              (agent-workspace-test-app--timers)
              (should (equal (agent-workspace-test-app--views) (list logs))))
            ;; Its panel closed too: nothing left, its session back to its
            ;; whole pane, not full size any more.
            (kill-buffer logs)
            (agent-workspace-test-app--timers)
            (should (equal (agent-workspace-test-app--stage) alone))
            (should-not (agent-workspace--app-full (agent-workspace--here)))))))))

;; ====== THE ISSUES ======

(defconst agent-workspace-test-app--bd
  (list :all (json-parse-string
              "[{\"id\":\"p-1\",\"title\":\"Fix the parser\",\"status\":\"in_progress\",\"assignee\":\"ada\",\"priority\":1,\"labels\":[\"build\"]},
                {\"id\":\"p-2\",\"title\":\"Build the lexer, a title long enough to need two rows in a column fifty wide\",\"status\":\"open\",\"priority\":1,\"labels\":[\"build\"]},
                {\"id\":\"p-3\",\"title\":\"Why does it crash\",\"status\":\"open\",\"priority\":2,\"labels\":[\"investigation\"]},
                {\"id\":\"p-4\",\"title\":\"Docs\",\"status\":\"open\",\"priority\":3},
                {\"id\":\"p-5\",\"title\":\"Release\",\"status\":\"open\",\"priority\":2,\"dependencies\":[{\"depends_on_id\":\"p-2\",\"type\":\"blocks\"}]},
                {\"id\":\"p-6\",\"title\":\"The epic\",\"status\":\"open\",\"issue_type\":\"epic\"}]"
              :object-type 'alist :array-type 'list)
        :ready (json-parse-string "[{\"id\":\"p-2\"},{\"id\":\"p-3\"},{\"id\":\"p-4\"},{\"id\":\"p-6\"}]"
                                  :object-type 'alist :array-type 'list)
        :done (json-parse-string "[{\"id\":\"p-0\",\"title\":\"Set up\",\"status\":\"closed\",\"assignee\":\"ken\",\"closed_at\":\"2026-01-01T10:00:00Z\"}]"
                                 :object-type 'alist :array-type 'list))
  "What bd answers, for the issue list's tests.")

(ert-deftest agent-workspace-app/issues-parsed-role-files-checked-once ()
  "bd's issues parsed: the role files checked once for all the ready ones'
roles, however many (doom-ijuj.6: each listed the role folders and read
every file's time)."
  (agent-workspace-test-app "parsed-roles-once"
    (let ((checked 0)
          (issues "[{\"id\":\"t-1\",\"title\":\"Build\",\"status\":\"open\",\"labels\":[\"build\"]},
                    {\"id\":\"t-2\",\"title\":\"Review\",\"status\":\"open\",\"labels\":[\"review\"]},
                    {\"id\":\"t-3\",\"title\":\"Test\",\"status\":\"open\",\"labels\":[\"test\"]}]"))
      (agent-workspace-roles project)
      (setf (nth 3 (gethash project agent-workspace--roles-cache)) (- (float-time) 5))
      (cl-letf* ((role-files (symbol-function 'agent-workspace--role-files))
                 ((symbol-function 'agent-workspace--role-files)
                  (lambda (&rest args) (cl-incf checked) (apply role-files args))))
        (let ((data (agent-workspace--issues-parse
                     project
                     (list :all (json-parse-string issues :object-type 'alist :array-type 'list)
                           :ready (json-parse-string "[{\"id\":\"t-1\"},{\"id\":\"t-2\"},{\"id\":\"t-3\"}]"
                                                     :object-type 'alist :array-type 'list)
                           :done nil))))
          (should (equal (mapcar (lambda (issue) (plist-get issue :role)) (plist-get data :ready))
                         '("builder" "reviewer" "tester")))
          (should (= checked 1)))))))

(ert-deftest agent-workspace-app/bd-s-blocked-status ()
  "An issue with bd's own blocked status (bd update --status blocked) is
under BLOCKED, by what blocks it if anything does, as an open one blocked
by another is; pinned and hooked ones aren't shown (doom-pbk.154: in no
section)."
  (agent-workspace-test-app "blocked-status"
    (let ((data (agent-workspace--issues-parse
                 project
                 (list :all (json-parse-string
                             "[{\"id\":\"t-1\",\"title\":\"Waits on legal\",\"status\":\"blocked\"},
                               {\"id\":\"t-2\",\"title\":\"Ready\",\"status\":\"open\"},
                               {\"id\":\"t-3\",\"title\":\"Needs t-2\",\"status\":\"blocked\",\"dependencies\":[{\"depends_on_id\":\"t-2\",\"type\":\"blocks\"}]},
                               {\"id\":\"t-4\",\"title\":\"Later\",\"status\":\"deferred\"},
                               {\"id\":\"t-5\",\"title\":\"Pinned\",\"status\":\"pinned\"},
                               {\"id\":\"t-6\",\"title\":\"Hooked\",\"status\":\"hooked\"}]"
                             :object-type 'alist :array-type 'list)
                       :ready (json-parse-string "[{\"id\":\"t-2\"}]" :object-type 'alist :array-type 'list)
                       :done nil))))
      (should (equal (mapcar (lambda (issue) (list (plist-get issue :id) (plist-get issue :blocked-by)))
                             (plist-get data :blocked))
                     '(("t-1" nil) ("t-3" ("t-2")))))
      (should (equal (mapcar (lambda (issue) (plist-get issue :id)) (plist-get data :ready)) '("t-2")))
      (should-not (plist-get data :doing)))))

(ert-deftest agent-workspace-app/the-issues ()
  "In progress (its agent's avatar and state), ready by the role it's for
(one nobody in the crew takes, flagged), blocked (by what), done today; a
long title on a second row; epics left out.  Every section open (DONE
TODAY folded as the app opens: the-issues-sections-fold)."
  (agent-workspace-test-app "issues"
    (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
      ;; No app: no issues, and nothing fetched for them.
      (should-not (agent-workspace-issues-data project))
      (let ((agent-workspace-issues-folded nil))
        (agent-workspace-open t))
      (with-current-buffer "*issues · issues*"
        (should (eq (agent-workspace-issues-ready project) 'none))
        (should-not (agent-workspace-issues-data project))
        (setq agent-workspace--issues-data (agent-workspace--issues-parse project agent-workspace-test-app--bd))
        ;; As fetched, for a package: the list's own.
        (should (eq (agent-workspace-issues-data project) agent-workspace--issues-data))
        (agent-workspace--issues-redraw project)
        ;; The ready ones as fetched, each its role's: the role picker counts
        ;; them (new.el).
        (should (equal (mapcar (lambda (issue) (list (plist-get issue :id) (plist-get issue :role)))
                               (agent-workspace-issues-ready project))
                       '(("p-2" "builder") ("p-3" "investigator") ("p-4" nil))))
        (should (string-search "  build ·1 ready  "
                               (nth 3 (assoc "builder" (agent-workspace--role-rows
                                                        (agent-workspace--role-facts project '("builder")) 200)))))
        (let ((text (buffer-substring-no-properties (point-min) (point-max))))
          (dolist (part '(" IN PROGRESS" " ▌A · p-1 Fix the parser" " READY" "builders  1" "p-2 Build the lexer, a"
                          "investigators  1" "nobody in the crew takes these" "p-3 Why does it crash"
                          "for any role  1" "p-4 Docs" " BLOCKED" "p-5 Release p-2" " DONE TODAY" "p-0 Set up"))
            (should (string-search part text)))
          ;; Under BLOCKED, what blocks an issue alone on its right.
          (should-not (string-search "⊘" text))
          (should-not (string-search "The epic" text))
          ;; The long title's second row, under its title.
          (should (string-match-p "\n +[a-z ]*two rows in a column" text)))
        ;; Its agent on its issue in progress; the cursor follows the selection.
        (goto-char (point-min))
        (should (agent-workspace--issues-goto-agent ada))
        (should (eq (agent-workspace--issues-agent-at) ada))
        ;; j goes issue by issue, a two-row issue one.
        (agent-workspace-issue-next)
        (should (equal (plist-get (get-text-property (point) 'agent-workspace-issue) :id) "p-2"))
        (agent-workspace-issue-next)
        (should (equal (plist-get (get-text-property (point) 'agent-workspace-issue) :id) "p-3"))))))

(ert-deftest agent-workspace-app/the-issues-in-progress-by-role ()
  "IN PROGRESS by the role of the agent on each issue, under READY's
headings, in its order (the roles', not the issues'): no role's icon on a
row, nor a blank for it.  One of somebody not in the crew: under the role
its labels are for, their name on its right; no role either way, last.
An issue handed to a reviewer goes under theirs, whatever its labels; a
role with none has no heading, one with no file any more keeps its own."
  (agent-workspace-test-app "doing-roles"
    (pcase-let* ((`(,_ada ,_ken ,rex) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder")
                                                                      '("rex" "reviewer")))
                 (issue (lambda (id who &rest labels)
                          (list :id id :title (concat "Title " id) :status "in_progress" :assignee who
                                :issue_type "task" :labels (vconcat labels))))
                 (drawn (lambda (&rest issues)
                          (let ((text (agent-workspace-test-app--text
                                       (agent-workspace--issues-lines
                                        project
                                        (agent-workspace--issues-parse
                                         project (list :all (apply #'agent-workspace-test-app--bd-json issues)
                                                       :ready nil :done nil))
                                        49))))
                            (mapcar (lambda (line) (replace-regexp-in-string "\\([^ ]\\) +zoe\\'" "\\1 zoe" line))
                                    (seq-take-while (lambda (line) (not (string-empty-p line))) text))))))
      (should (equal (funcall drawn
                              (funcall issue "p-1" "rex" "review")
                              (funcall issue "p-2" "zoe")
                              (funcall issue "p-3" "ada" "build")
                              (funcall issue "p-4" "zoe" "build")
                              (funcall issue "p-5" "ken" "build"))
                     '(" ▾ IN PROGRESS (5)"
                       "  ⚙ builders  3"
                       " ▌A t p-3 Title p-3"
                       "    t p-4 Title p-4 zoe"
                       " ▌K t p-5 Title p-5"
                       "  ◎ reviewers  1"
                       " ▌R t p-1 Title p-1"
                       "  no role  1"
                       "    t p-2 Title p-2 zoe")))
      ;; Handed on: its agent's role, not its labels'.
      (should (equal (funcall drawn (funcall issue "p-3" "rex" "build"))
                     '(" ▾ IN PROGRESS (1)" "  ◎ reviewers  1" " ▌R t p-3 Title p-3")))
      ;; Nobody on one: none of READY's flag.
      (should (equal (funcall drawn (funcall issue "p-6" "zoe" "investigation"))
                     '(" ▾ IN PROGRESS (1)" "  ⌕ investigators  1" "    t p-6 Title p-6 zoe")))
      ;; Its role's file gone: still listed.
      (setf (agent-workspace-agent-role rex) "ghost")
      (should (equal (funcall drawn (funcall issue "p-1" "rex" "review") (funcall issue "p-2" "zoe"))
                     '(" ▾ IN PROGRESS (2)" "  · ghosts  1" " ▌R t p-1 Title p-1"
                       "  no role  1" "    t p-2 Title p-2 zoe"))))))

(ert-deftest agent-workspace-app/the-cursor-in-the-roles-in-progress ()
  "In IN PROGRESS, j and k go from issue to issue over the roles' headings;
drawn again, its issue under another role's heading now, the cursor is
still on it, at the same column; TAB folds the section, headings and all."
  (agent-workspace-test-app "doing-cursor"
    (agent-workspace-test-app--crew '("ada" "builder") '("rex" "reviewer"))
    (agent-workspace-open t)
    (with-current-buffer "*issues · doing-cursor*"
      (cl-flet ((draw (who)
                  (setq agent-workspace--issues-data
                        (agent-workspace--issues-parse
                         project (list :all (agent-workspace-test-app--bd-json
                                             (list :id "p-1" :title "Lexer" :status "in_progress" :assignee who)
                                             '(:id "p-2" :title "Parser" :status "in_progress" :assignee "rex"))
                                       :ready nil :done nil)))
                  (agent-workspace--issues-redraw project))
                (at () (plist-get (get-text-property (point) 'agent-workspace-issue) :id))
                (heading () (save-excursion
                              (while (not (get-text-property (point) 'agent-workspace-role)) (forward-line -1))
                              (get-text-property (point) 'agent-workspace-role))))
        (draw "ada")
        (agent-workspace--issues-goto-id "p-1")
        (should (equal (heading) "builder"))
        (agent-workspace-issue-next)
        (should (equal (list (at) (heading)) '("p-2" "reviewer")))
        (agent-workspace-issue-previous)
        (should (equal (at) "p-1"))
        (search-forward "Lex")
        (let ((column (current-column)))
          (draw "rex")
          (should (equal (list (at) (heading) (current-column)) (list "p-1" "reviewer" column))))
        (should-not (string-search "builders" (buffer-string)))
        (agent-workspace-issue-fold)
        (should (equal (agent-workspace-test-app--heading 'doing) "▸ IN PROGRESS (2)"))
        (should-not (string-search "reviewers" (buffer-string)))))))

(ert-deftest agent-workspace-app/an-issue-in-progress-to-the-edge ()
  "In progress, a title with nothing on its right fills its rows
before it wraps, over the place a glyph on the right has: to the blank at
the list's edge, in a terminal the column for a $ after it; wrapped under
its start, in a narrow list too, never past the edge.  With a name on its
right, or the mark of no flow, it ends before it.  Another section's title
as before."
  (agent-workspace-test-app "edge"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (cl-flet* ((issue (title &rest more)
                 (append more (list :id "p-1" :title title :status 'in_progress :assignee "ada")))
               (rows (issue width)
                 (mapcar #'substring-no-properties (agent-workspace--issue-lines project issue width))))
      (dolist (gui '(nil t))
        (cl-letf (((symbol-function 'agent-workspace--graphic-p) (lambda () gui))
                  ((symbol-function 'agent-workspace--nerd) #'ignore))
          (dolist (width '(49 23))
            (ert-info ((format "%s, %d" (if gui "GUI" "terminal") width))
              (let* ((edge (if gui width (1- width)))
                     (start (string-search "x" (car (rows (issue "x") width))))
                     (room (- edge start)))
                (should (= start 10))
                ;; As long as the row: on it whole; a column longer: wrapped.
                (should (equal (mapcar #'string-width (rows (issue (concat "a " (make-string (- room 2) ?x))) width))
                               (list edge)))
                (should (equal (rows (issue (concat "a " (make-string (- room 1) ?x))) width)
                               (list (string-trim-right (car (rows (issue "a") width)))
                                     (concat (make-string start ?\s) (make-string (- room 1) ?x)))))
                ;; Its next rows, and the one cut, to the edge too.
                (should (equal (mapcar #'string-width (rows (issue (make-string 200 ?x)) width))
                               (list edge edge edge)))
                ;; Something on its right: before it.
                (dolist (issue (list (issue (make-string 200 ?x) :assignee "zoe")
                                     (issue (make-string 200 ?x) :no-flow "no flow: label")))
                  (let ((row (car (rows issue width))))
                    (should (string-match-p "x +\\(zoe\\|⇶ ?\\) \\'" row))
                    (should (<= (string-width row) (1+ edge))))))))
          ;; READY: a column kept, and the right's blank, as before.
          (should (equal (mapcar (lambda (row) (string-width (string-trim-right row)))
                                 (rows (list :id "p-1" :title (make-string 200 ?x) :status 'ready) 49))
                         '(47 48 48))))))))

(defun agent-workspace-test-app--heading (section)
  "The issue list's SECTION's heading as drawn, its spaces squeezed:
\"▸ DONE TODAY (1)\"; nil, none."
  (save-excursion
    (when (agent-workspace--issues-goto-section section)
      (string-join (split-string (buffer-substring-no-properties (point) (line-end-position))) " "))))

(ert-deftest agent-workspace-app/the-issues-sections-fold ()
  "DONE TODAY folded as the app opens: its heading and count, ▸ before it,
its issues not drawn; the others open, ▾.  j stops on a folded heading,
TAB on it opens it (the cursor stays), TAB on an issue folds its section
\(the cursor on its heading), RET on a heading folds or opens it too;
any section's heading the same (doom-pbk.204)."
  (agent-workspace-test-app "folds"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (with-current-buffer "*issues · folds*"
      (setq agent-workspace--issues-data (agent-workspace--issues-parse project agent-workspace-test-app--bd))
      (agent-workspace--issues-redraw project)
      (cl-flet ((text () (buffer-substring-no-properties (point-min) (point-max)))
                (at () (or (plist-get (get-text-property (point) 'agent-workspace-issue) :id)
                           (get-text-property (point) 'agent-workspace-section))))
        (should (equal agent-workspace--issues-folded '(deferred done)))
        (should (eq (key-binding (kbd "TAB")) #'agent-workspace-issue-fold))
        (should (eq (key-binding (kbd "<tab>")) #'agent-workspace-issue-fold))
        (should (equal (mapcar #'agent-workspace-test-app--heading '(doing ready blocked done))
                       '("▾ IN PROGRESS (1)" "▾ READY (3)" "▾ BLOCKED (1)" "▸ DONE TODAY (1)")))
        (should-not (string-search "Set up" (text)))
        ;; Nothing under it: the list ends with it.
        (should (equal (string-join (split-string (car (last (split-string (text) "\n" t)))) " ")
                       "▸ DONE TODAY (1)"))
        ;; j from the last issue: DONE TODAY's heading, then nowhere further.
        (agent-workspace--issues-goto-id "p-5")
        (agent-workspace-issue-next)
        (should (eq (at) 'done))
        (agent-workspace-issue-next)
        (should (eq (at) 'done))
        ;; TAB on it: opened, the cursor still on it; j, its issue.
        (agent-workspace-issue-fold)
        (should (eq (at) 'done))
        (should (equal (agent-workspace-test-app--heading 'done) "▾ DONE TODAY (1)"))
        (should (string-search "p-0 Set up" (text)))
        (agent-workspace-issue-next)
        (should (equal (at) "p-0"))
        ;; TAB on the issue: its section folded, the cursor on its heading.
        (agent-workspace-issue-fold)
        (should (eq (at) 'done))
        (should-not (string-search "Set up" (text)))
        ;; RET on the heading: opened; again, folded.
        (agent-workspace-issue-open)
        (should (string-search "p-0 Set up" (text)))
        (should (eq (at) 'done))
        (agent-workspace-issue-open)
        (should-not (string-search "Set up" (text)))
        ;; READY the same: folded to its heading and count, its role groups
        ;; gone with it; j and k stop on it.
        (agent-workspace--issues-goto-section 'ready)
        (agent-workspace-issue-fold)
        (should (equal (agent-workspace-test-app--heading 'ready) "▸ READY (3)"))
        (dolist (gone '("investigators" "Build the lexer" "for any role" "Docs"))
          (should-not (string-search gone (text))))
        (should (equal agent-workspace--issues-folded '(ready done deferred)))
        (agent-workspace--issues-goto-id "p-1")
        (agent-workspace-issue-next)
        (should (eq (at) 'ready))
        (agent-workspace-issue-next)
        (should (equal (at) "p-5"))
        (agent-workspace-issue-previous 2)
        (should (equal (at) "p-1"))
        ;; IN PROGRESS folded: nothing under it, not even "nobody on an issue".
        (agent-workspace-issue-fold)
        (should (eq (at) 'doing))
        (should (equal (agent-workspace-test-app--heading 'doing) "▸ IN PROGRESS (1)"))
        (should-not (string-search "Fix the parser" (text)))
        ;; The list's first line a folded heading: the cursor there, drawn
        ;; anew from nowhere (its agent's issue folded away).
        (goto-char (point-max))
        (set-window-point (get-buffer-window (current-buffer) t) (point-max))
        (agent-workspace--issues-redraw project)
        (should (eq (at) 'doing))
        ;; Not in a section: said.
        (setq agent-workspace--issues-data (list :error "bd failed"))
        (agent-workspace--issues-redraw project)
        (goto-char (point-min))
        (should (equal (cadr (should-error (agent-workspace-issue-fold) :type 'user-error))
                       "Not in a section of the issue list: TAB on its heading folds it"))))))

(ert-deftest agent-workspace-app/the-issues-folded-lines ()
  "The list's lines with sections folded: each folded one's heading alone,
its count kept, ▸ before it; nothing folded, every line as before
\(doom-pbk.204)."
  (agent-workspace-test-app "folded-lines"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (let ((data (agent-workspace--issues-parse project agent-workspace-test-app--bd)))
      (cl-flet ((lines (folded)
                  (mapcar (lambda (line) (string-join (split-string (substring-no-properties line)) " "))
                          (agent-workspace--issues-lines project data 49 folded))))
        (should (equal (lines '(doing ready blocked done))
                       '("▸ IN PROGRESS (1)" "" "▸ READY (3)" "" "▸ BLOCKED (1)" "" "▸ DONE TODAY (1)")))
        (should (equal (length (lines nil)) (+ (length (lines '(done))) 1)))
        (should (member "▾ DONE TODAY (1)" (lines nil)))
        ;; Each heading carries its section, a folded one too.
        (should (equal (delq nil (mapcar (lambda (line) (get-text-property 0 'agent-workspace-section line))
                                         (agent-workspace--issues-lines project data 49 '(ready))))
                       '(doing ready blocked done)))))))

(ert-deftest agent-workspace-app/a-title-of-wide-characters ()
  "A title of wide characters without spaces (CJK) wraps onto its rows (3
at most; 2, 1), cut by columns, never past its end; the issue list drawn
and the app laid out at 35, 50 and 80 columns (doom-pbk.42)."
  (let ((title "修复解析器的错误处理问题在边界"))
    (should (equal (agent-workspace--wrap-title title 20 30) '("修复解析器的错误处理" "问题在边界")))
    (should (equal (agent-workspace--wrap-title title 21 30) '("修复解析器的错误处理" "问题在边界")))
    (should (equal (agent-workspace--wrap-title title 20 6 2) '("修复解析器的错误处理" "问题…")))
    (should (equal (agent-workspace--wrap-title title 20 6) '("修复解析器的错误处理" "问题在" "边界")))
    (should (equal (agent-workspace--wrap-title title 20 4) '("修复解析器的错误处理" "问题" "在…")))
    ;; Words of wide characters: cut at a space, by columns.
    (should (equal (agent-workspace--wrap-title "修复 解析器的错误 处理问题" 17 30)
                   '("修复 解析器的错误" "处理问题")))
    (should (equal (agent-workspace--wrap-title "Fix the parser's recovery" 10 30) '("Fix the" "parser's recovery"))))
  (agent-workspace-test-app "wide"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (let ((data (list :all (json-parse-string
                            "[{\"id\":\"w-1\",\"title\":\"修复解析器的错误处理问题在边界情况下的崩溃\",\"status\":\"open\",\"priority\":1,\"labels\":[\"build\"]}]"
                            :object-type 'alist :array-type 'list)
                      :ready (json-parse-string "[{\"id\":\"w-1\"}]" :object-type 'alist :array-type 'list)
                      :done nil)))
      (dolist (width '(35 50 80))
        (let ((agent-workspace-issues-width width))
          (agent-workspace-open t)
          (with-current-buffer (agent-workspace--issues-buffer project)
            (setq agent-workspace--issues-data (agent-workspace--issues-parse project data))
            (agent-workspace--issues-redraw project)
            (agent-workspace-layout (agent-workspace--app project))
            (let ((rows (seq-filter (lambda (line) (string-match-p "[修复问题情况崩溃]" line))
                                    (split-string (buffer-substring-no-properties (point-min) (point-max)) "\n"))))
              (should (<= 1 (length rows) 3))
              (should (string-search "修复" (car rows)))
              (dolist (row rows)
                (should (<= (string-width row) (window-width (get-buffer-window (current-buffer))))))))
          (agent-workspace--close-app project))))))

(ert-deftest agent-workspace-app/the-issues-redrawn-the-cursor-stays ()
  "The issue list drawn again (an agent's state changing, a fetch): the
cursor where it was in its issue (its line and column, a second row too),
a region kept, still active (doom-pbk.49)."
  (agent-workspace-test-app "cursor-stays"
    (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
      (agent-workspace-open t)
      (let* ((buffer (agent-workspace--issues-buffer project))
             (window (get-buffer-window buffer)))
        (with-current-buffer buffer
          (setq agent-workspace--issues-data (agent-workspace--issues-parse project agent-workspace-test-app--bd))
          (agent-workspace--issues-redraw project))
        (with-selected-window window
          ;; In p-2's second row, mid-word; the mark in p-3's title.
          (goto-char (point-min))
          (search-forward "two rows")
          (backward-char 3)
          (let ((line (line-number-at-pos)) (column (current-column)))
            (save-excursion
              (goto-char (point-min))
              (search-forward "Why does")
              (set-mark (point)))
            (activate-mark)
            (let ((mark-line (line-number-at-pos (mark))) (mark-column (save-excursion (goto-char (mark)) (current-column)))
                  (deactivate-mark nil))
              (setf (agent-workspace-agent-state ada) 'working)
              (agent-workspace--issues-redraw project)
              (should (= (line-number-at-pos (window-point window)) line))
              (should (= (save-excursion (goto-char (window-point window)) (current-column)) column))
              (should (= (line-number-at-pos (mark)) mark-line))
              (should (= (save-excursion (goto-char (mark)) (current-column)) mark-column))
              (should mark-active)
              (should-not deactivate-mark))))))))

(defconst agent-workspace-test-app--typed
  (list :all (json-parse-string
              "[{\"id\":\"t-1\",\"title\":\"Fix the parser\",\"status\":\"in_progress\",\"assignee\":\"ada\",\"issue_type\":\"bug\"},
                {\"id\":\"t-2\",\"title\":\"Sparkles, a title long enough to need two rows in a column fifty wide\",\"status\":\"open\",\"priority\":1,\"issue_type\":\"feature\"},
                {\"id\":\"t-3\",\"title\":\"A task\",\"status\":\"open\",\"priority\":2,\"issue_type\":\"task\"},
                {\"id\":\"t-4\",\"title\":\"A chore\",\"status\":\"open\",\"priority\":2,\"issue_type\":\"chore\"},
                {\"id\":\"t-5\",\"title\":\"A decision\",\"status\":\"open\",\"priority\":2,\"issue_type\":\"decision\"},
                {\"id\":\"t-6\",\"title\":\"A custom type\",\"status\":\"open\",\"priority\":3,\"issue_type\":\"spike\"},
                {\"id\":\"t-7\",\"title\":\"No type\",\"status\":\"open\",\"priority\":3},
                {\"id\":\"t-8\",\"title\":\"Blocked\",\"status\":\"open\",\"issue_type\":\"bug\",\"dependencies\":[{\"depends_on_id\":\"t-3\",\"type\":\"blocks\"}]}]"
              :object-type 'alist :array-type 'list)
        :ready (json-parse-string "[{\"id\":\"t-2\"},{\"id\":\"t-3\"},{\"id\":\"t-4\"},{\"id\":\"t-5\"},{\"id\":\"t-6\"},{\"id\":\"t-7\"}]"
                                  :object-type 'alist :array-type 'list)
        :done (json-parse-string "[{\"id\":\"t-0\",\"title\":\"Set up\",\"status\":\"closed\",\"issue_type\":\"task\",\"assignee\":\"ada\",\"closed_at\":\"2026-01-01T10:00:00Z\"}]"
                                 :object-type 'alist :array-type 'list))
  "What bd answers, issues of every type, for the type column's tests.")

(defun agent-workspace-test-app--rows (project data)
  "PROJECT's issue list's rows from bd's answers DATA, as drawn 49 columns
wide: (ID . FIRST-ROW) each, its first row, in order."
  (let ((rows nil))
    (dolist (line (agent-workspace--issues-lines project (agent-workspace--issues-parse project data) 49))
      (when-let* ((issue (get-text-property 0 'agent-workspace-issue line))
                  ((not (assoc (plist-get issue :id) rows))))
        (push (cons (plist-get issue :id) line) rows)))
    (nreverse rows)))

(defun agent-workspace-test-app--type-at (row)
  "ROW's type column, before its id: (GLYPH FACE HELP)."
  (let ((at (- (string-match "\\b[a-z]-[0-9] " row) 2)))
    (list (substring-no-properties row at (1+ at)) (get-text-property at 'face row)
          (get-text-property at 'help-echo row))))

(ert-deftest agent-workspace-app/an-issue-in-no-flow-marked ()
  "In a project with flows, an open issue for a role and in none of them is
marked in every section, why under the mouse, still under its role; no
other is, and without flows none is."
  (agent-workspace-test-app "no-flow"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (let ((data (list :all (json-parse-string
                            "[{\"id\":\"t-1\",\"title\":\"One\",\"status\":\"in_progress\",\"assignee\":\"ada\",\"labels\":[\"build\"]},
                              {\"id\":\"t-2\",\"title\":\"Two\",\"status\":\"open\",\"labels\":[\"build\"],\"priority\":1},
                              {\"id\":\"t-3\",\"title\":\"Three\",\"status\":\"open\",\"labels\":[\"build\",\"flow:tikcet\"]},
                              {\"id\":\"t-4\",\"title\":\"Four\",\"status\":\"open\",\"labels\":[\"build\",\"flow:ticket\"]},
                              {\"id\":\"t-5\",\"title\":\"Five\",\"status\":\"open\",\"labels\":[\"urgent\"]},
                              {\"id\":\"t-6\",\"title\":\"Six\",\"status\":\"blocked\",\"labels\":[\"build\"]}]"
                            :object-type 'alist :array-type 'list)
                      :ready (json-parse-string "[{\"id\":\"t-2\"},{\"id\":\"t-3\"},{\"id\":\"t-4\"},{\"id\":\"t-5\"}]"
                                                :object-type 'alist :array-type 'list)
                      :done (json-parse-string "[{\"id\":\"t-0\",\"title\":\"Zero\",\"status\":\"closed\",\"labels\":[\"build\"],\"closed_at\":\"2026-01-01T10:00:00Z\"}]"
                                               :object-type 'alist :array-type 'list))))
      (cl-flet ((marked ()
                  (cl-loop for (id . row) in (agent-workspace-test-app--rows project data)
                           for at = (string-search "⇶" row)
                           when at collect (list id (get-text-property at 'face row) (get-text-property at 'help-echo row)))))
        (should-not (marked))
        ;; The only flow's file with errors: its issue, and one of a flow there isn't.
        (agent-workspace-test-flows-broken "ticket"
          (should (equal (marked)
                         '(("t-3" warning "in no flow: flow:tikcet: no such flow (none without errors)")
                           ("t-4" warning "in no flow: flow:ticket: its file has errors \
(.agent-workspace/flows/ticket.yml:7: role bulder: no such role (builder, user))")))))
        (cl-letf (((symbol-function 'agent-workspace-flows)
                   (lambda (&optional _) agent-workspace-test-flows--data)))
          (let ((marked (marked)))
            (should (equal (mapcar #'car marked) '("t-1" "t-2" "t-3" "t-6")))
            (pcase-dolist (`(,id ,face ,why) marked)
              (should (eq face 'warning))
              (should (string-prefix-p (if (equal id "t-3") "in no flow: flow:tikcet: no such flow" "in no flow: no flow: label")
                                       why))))
          ;; Ready for its role as ever.
          (let ((ready (plist-get (agent-workspace--issues-parse project data) :ready)))
            (should (equal (mapcar (lambda (issue) (list (plist-get issue :id) (plist-get issue :role))) ready)
                           '(("t-2" "builder") ("t-3" "builder") ("t-4" "builder") ("t-5" nil))))))))))

(ert-deftest agent-workspace-app/the-issues-types ()
  "Each issue's type before its id, a column of its own lined up from row to
row, in every section: in a terminal its first letter in the Beads panel's
colour (config/beads/look.el's, read there), its word on hover; a type with
no look, or none, a dim ·, the column kept; done today's dimmed. A long
title's second row starts under its title."
  (agent-workspace-test-app "types"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (let ((rows (agent-workspace-test-app--rows project agent-workspace-test-app--typed)))
      (should (equal (mapcar #'car rows) '("t-1" "t-2" "t-3" "t-4" "t-5" "t-6" "t-7" "t-8" "t-0")))
      ;; Lined up: the avatar's 2 columns (or none), the type, its id.
      (pcase-dolist (`(,id . ,row) rows)
        (should (string-match-p (concat "\\` .. [a-z·] " id " ")
                                (substring-no-properties row))))
      (should (string-prefix-p " ▌A b t-1 Fix the parser" (substring-no-properties (cdr (assoc "t-1" rows)))))
      (should (equal (mapcar (lambda (row) (agent-workspace-test-app--type-at (cdr row))) rows)
                     '(("b" error "bug") ("f" success "feature") ("t" font-lock-function-name-face "task")
                       ("c" shadow "chore") ("d" font-lock-type-face "decision")
                       ("·" shadow "spike") ("·" shadow nil)
                       ("b" error "bug") ("t" shadow "task"))))
      ;; Read from the Beads panel's look: its change is the list's.
      (let ((agent-workspace-issue-types '(("bug" "nf-cod-debug" warning))))
        (should (equal (agent-workspace-test-app--type-at (cdr (assoc "t-1" (agent-workspace-test-app--rows project agent-workspace-test-app--typed))))
                       '("b" warning "bug")))
        (should (equal (agent-workspace-test-app--type-at (cdr (assoc "t-2" (agent-workspace-test-app--rows project agent-workspace-test-app--typed))))
                       '("·" shadow "feature"))))
      ;; Without it (no Doom): a dim · each, the column kept.
      (let ((agent-workspace-issue-types nil))
        (should (string-prefix-p " ▌A · t-1 Fix the parser"
                                 (substring-no-properties (cdr (assoc "t-1" (agent-workspace-test-app--rows project agent-workspace-test-app--typed))))))))
    ;; The long title's second row, under its title.
    (let* ((lines (agent-workspace--issues-lines project (agent-workspace--issues-parse project agent-workspace-test-app--typed) 49))
           (first (seq-find (lambda (line) (string-search "t-2 Sparkles" line)) lines))
           (second (cadr (member first lines))))
      (should (equal (plist-get (get-text-property 0 'agent-workspace-issue second) :id) "t-2"))
      (should (string-match-p "\\` +[a-z ]*two rows in a column" second))
      (should (= (- (length second) (length (string-trim-left second)))
                 (string-search "Sparkles" first))))))

(ert-deftest agent-workspace-app/a-title-on-three-rows ()
  "A long title on 3 rows at most (`agent-workspace-issues-title-rows'),
cut at its words, then with … on its last; each row after the first
under its start, carrying its issue.  The option at 2: on two, as before;
at 1: its row alone.  Set with `setopt' while the app runs: its list
drawn again at once."
  (let ((title "Fix the parser's recovery after a bad token so the rest of the file still parses and the editor keeps its colours"))
    (should (equal (agent-workspace--wrap-title title 20 30)
                   '("Fix the parser's" "recovery after a bad token so" "the rest of the file still pa…")))
    (should (equal (agent-workspace--wrap-title title 20 30 2) '("Fix the parser's" "recovery after a bad token so…")))
    (should (equal (agent-workspace--wrap-title title 20 30 1) '("Fix the parser's re…")))
    (should (equal (agent-workspace--wrap-title "Fix the parser" 20 30) '("Fix the parser")))
    (should (equal (agent-workspace--wrap-title title 20 30 0) '("Fix the parser's re…")))
    (let ((agent-workspace-issues-title-rows 2))
      (should (equal (agent-workspace--wrap-title title 20 30) '("Fix the parser's" "recovery after a bad token so…")))))
  (should (eql (eval (car (get 'agent-workspace-issues-title-rows 'standard-value)) t) 3))
  (agent-workspace-test-app "rows"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (let* ((issues (list :all (agent-workspace-test-app--bd-json
                               '(:id "r-1" :title "Agent workspace: the issue list wider, its titles on three rows at most, and RET opening an issue below the list, between it and the minimap"
                                 :status "open" :priority 2 :issue_type "feature" :labels ["build"]))
                         :ready (agent-workspace-test-app--bd-json '(:id "r-1"))
                         :done nil))
           (data (agent-workspace--issues-parse project issues))
           (rows (lambda ()
                   (mapcar (lambda (line) (string-trim (substring-no-properties line)))
                           (seq-filter (lambda (line) (equal (plist-get (get-text-property 0 'agent-workspace-issue line) :id)
                                                             "r-1"))
                                       (agent-workspace--issues-lines project data 49))))))
      (let ((agent-workspace-issues-title-rows 3))
        (let ((lines (seq-filter (lambda (line) (get-text-property 0 'agent-workspace-issue line))
                                 (agent-workspace--issues-lines project data 49))))
          (should (= (length lines) 3))
          ;; Under its title, each.
          (dolist (line (cdr lines))
            (should (= (- (length line) (length (string-trim-left line)))
                       (string-search "Agent" (car lines))))))
        (should (equal (funcall rows)
                       '("f r-1 Agent workspace: the issue list"
                         "wider, its titles on three rows at"
                         "most, and RET opening an issue below …"))))
      (let ((agent-workspace-issues-title-rows 2))
        (should (= (length (funcall rows)) 2))
        (should (string-suffix-p "…" (cadr (funcall rows)))))
      (let ((agent-workspace-issues-title-rows 1))
        (should (= (length (funcall rows)) 1))
        (should (string-search "Agent workspace: the" (car (funcall rows)))))
      ;; Set while the app runs: its list drawn again at once.
      (let ((agent-workspace-issues-title-rows 3))
        (agent-workspace-open t)
        (with-current-buffer "*issues · rows*"
          (setq agent-workspace--issues-data data)
          (agent-workspace--issues-redraw project)
          (cl-flet ((drawn () (count-matches "wider, its\\|most, and RET" (point-min) (point-max))))
            (should (= (drawn) 2))
            (setopt agent-workspace-issues-title-rows 1)
            (should (= (drawn) 0))
            (setopt agent-workspace-issues-title-rows 3)
            (should (= (drawn) 2))))))))

;; ====== AN ISSUE, BELOW THE LIST ======

(defun agent-workspace-test-app--stand-in-issues (issues)
  "The stand-in bd's issues in `default-directory' (a project's): ISSUES,
plists of bd's fields (an array a vector)."
  (agent-workspace-test-stand-in-bd-init)
  (write-region (json-serialize (list :next 100 :issues (vconcat issues))) nil ".beads/stand-in.json" nil 'silent))

(defconst agent-workspace-test-app--below
  '((:id "b-1" :title "Build the lexer" :status "open" :priority 1 :issue_type "feature" :labels ["build" "lexer"]
     :description "The lexer, so the parser has tokens.\n- its tokens, each with where it starts and ends in the file, a long item\n- its errors"
     :acceptance_criteria "- It lexes every file of the tests.\n- [x] It's quick" :design "A table of states."
     :notes "Started on it.")
    (:id "b-2" :title "Fix the parser" :status "in_progress" :priority 2 :issue_type "bug" :assignee "ada"))
  "Two issues, b-1 with every field bd shows.")

(defun agent-workspace-test-app--below-data (project issues)
  "PROJECT's issue list's data, ISSUES (plists of bd's fields) fetched."
  (agent-workspace--issues-parse
   project (list :all (apply #'agent-workspace-test-app--bd-json issues)
                 :ready (agent-workspace-test-app--bd-json '(:id "b-1"))
                 :done nil)))

(defun agent-workspace-test-app--click (window pos)
  "A click (mouse-1) at POS in WINDOW, as the event Emacs makes of it:
made here, batch Emacs drawing nothing to tell where POS is."
  (list 'mouse-1 (list window pos '(0 . 0) 0)))

(defun agent-workspace-test-app--list (project)
  "PROJECT's issue list's window, made anew as the app is laid out."
  (get-buffer-window (agent-workspace--issues-buffer project)))

(defun agent-workspace-test-app--left-back (project)
  "Non-nil if PROJECT's left column is its list and its minimap alone,
the list as tall as the minimap leaves it.  (Batch Emacs's frame its
terminal's size again once it's redisplayed: a test's waits.)"
  (let ((left (agent-workspace-test-app--left))
        (name (file-name-nondirectory (directory-file-name project))))
    (and (equal (mapcar #'car left) (list (format "*issues · %s*" name) (format "*minimap · %s*" name)))
         (= (apply #'+ (mapcar #'cadr left)) (window-total-height (frame-root-window))))))

(defun agent-workspace-test-app--left ()
  "The left column's windows, top down: (BUFFER-NAME HEIGHT) each."
  (mapcar (lambda (window) (list (buffer-name (window-buffer window)) (window-total-height window)))
          (seq-sort-by (lambda (window) (nth 1 (window-edges window))) #'<
                       (seq-filter (lambda (window) (eq (window-parameter window 'window-side) 'left))
                                   (window-list nil 'nomini)))))

(ert-deftest agent-workspace-app/ret-reads-the-issue-in-the-stage-s-place ()
  "RET on an issue, `agent-workspace-issue-view-place' `stage': it read in
the stage's place, the cursor in it; the list and the minimap stay,
nothing opens below the list.  Its
header line its type, id, title and badges; its labels, its sections as
Markdown (a list item's rows under its text), its acceptance criteria as
boxes, counted.  The list's cursor moving (j, k): the reader follows, the
cursor staying in the list.  n and p there: the list's next and
previous.  Laid out again: still there.  q: the stage back, the cursor in
the list."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-app "reader"
      (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
        (agent-workspace-test-app--stand-in-issues agent-workspace-test-app--below)
        (let* ((agent-workspace-minimap t)
               (agent-workspace-issue-view-place 'stage)
               (app (agent-workspace-open t))
               (left (mapcar #'car (agent-workspace-test-app--left)))
               (list (agent-workspace-test-app--list project)))
          (should (equal left '("*issues · reader*" "*minimap · reader*")))
          (with-current-buffer "*issues · reader*"
            (setq agent-workspace--issues-data (agent-workspace-test-app--below-data project agent-workspace-test-app--below))
            (agent-workspace--issues-redraw project)
            (select-window list)
            (agent-workspace--issues-goto-id "b-1")
            (set-window-point list (point))
            (agent-workspace-issue-open))
          (let* ((buffer (get-buffer "*issue · reader*"))
                 (window (get-buffer-window buffer))
                 (fetched (lambda (id)
                            (prog1 (agent-workspace-test-wait-for
                                    (lambda () (and (equal (buffer-local-value 'agent-workspace--reader-id buffer) id)
                                                    (not (buffer-local-value 'agent-workspace--reader-fetch buffer))
                                                    (not (buffer-local-value 'agent-workspace--reader-soon buffer))
                                                    (consp (plist-get (buffer-local-value 'agent-workspace--reader-data
                                                                                          buffer)
                                                                      :issue)))))
                              ;; The wait gave the batch frame its own size back.
                              (let ((selected (window-buffer (selected-window))))
                                (agent-workspace-test-frame-size 220 40)
                                (agent-workspace-layout app)
                                (select-window (get-buffer-window selected)))
                              (setq window (get-buffer-window buffer)
                                    list (agent-workspace-test-app--list project))))))
            (should (eq (agent-workspace--app-view app) 'reader))
            (should (eq (selected-window) window))
            ;; In the stage's place: the left column as it was.
            (should-not (window-parameter window 'window-side))
            (should (equal (mapcar #'car (agent-workspace-test-app--left)) left))
            (should-not (get-buffer-window (agent-workspace-agent-buffer ada)))
            (should (funcall fetched "b-1"))
            (with-current-buffer buffer
              (should buffer-read-only)
              (let ((header (agent-workspace-test-app--reader-header window)))
                (dolist (part '("b-1" "Build the lexer" "[f feature]" "[P1 high]" "[○ open]"))
                  (should (string-search part header))))
              (let ((text (buffer-substring-no-properties (point-min) (point-max))))
                (dolist (part '("[build · for the builders] [lexer]" "▾ Description" "The lexer, so the parser has tokens."
                                "• its errors" "▾ Design" "A table of states." "▾ Acceptance · 1 of 2"
                                "□ It lexes every file of the tests." "✓ It's quick" "▾ Notes" "Started on it."
                                "▾ Story" "filed it"))
                  (should (string-search part text)))
                (should (< (string-search "Description" text) (string-search "Design" text)
                           (string-search "Acceptance" text) (string-search "Notes" text) (string-search "Story" text)))
                ;; At a reading width: no line past it.
                (should (<= (apply #'max (mapcar #'string-width (split-string text "\n"))) 80))
                (should (string-search "• its tokens, each with where it starts and ends in the file" text))))
            ;; The list's cursor on b-2: the reader follows it, the cursor in the list.
            (select-window list)
            (with-current-buffer "*issues · reader*"
              (agent-workspace--issues-goto-id "b-2")
              (set-window-point list (point))
              (agent-workspace--issues-moved))
            (should (eq (selected-window) list))
            (should (equal (buffer-local-value 'agent-workspace--reader-id buffer) "b-2"))
            (should (funcall fetched "b-2"))
            (should (string-search "Fix the parser" (agent-workspace-test-app--reader-header window)))
            ;; Its holder: ada, in the crew, at the desk.
            (should (string-search "ada · builder" (with-current-buffer buffer (buffer-string))))
            ;; n and p: the list's order (b-2, in progress, before b-1), its cursor too.
            (select-window window)
            (with-current-buffer buffer
              (agent-workspace-reader-next)
              (should (equal agent-workspace--reader-id "b-1"))
              (should (equal (plist-get (with-current-buffer "*issues · reader*"
                                          (get-text-property (window-point list) 'agent-workspace-issue))
                                        :id)
                             "b-1"))
              ;; None after b-1 (DONE TODAY folded): it stays, the list's cursor too.
              (agent-workspace-reader-next)
              (should (equal agent-workspace--reader-id "b-1"))
              (should (equal (plist-get (with-current-buffer "*issues · reader*"
                                          (get-text-property (window-point list) 'agent-workspace-issue))
                                        :id)
                             "b-1"))
              (agent-workspace-reader-previous)
              (should (equal agent-workspace--reader-id "b-2")))
            (should (funcall fetched "b-2"))
            ;; Laid out again: still there.
            (agent-workspace-layout app)
            (should (get-buffer-window buffer))
            (should (equal (mapcar #'car (agent-workspace-test-app--left)) left))
            ;; q: the stage back, the cursor where RET was pressed.
            (select-window (get-buffer-window buffer))
            (with-current-buffer buffer
              (should (eq (key-binding "q") #'agent-workspace-reader-quit))
              (agent-workspace-reader-quit))
            (should (eq (agent-workspace--app-view app) 'stage))
            (should-not (get-buffer-window buffer))
            (should (get-buffer-window (agent-workspace-agent-buffer ada)))
            (should (eq (window-buffer (selected-window)) (get-buffer "*issues · reader*")))))))))

(defun agent-workspace-test-app--flow-issue (sent-back)
  "An issue in the flow ticket, for the stand-in bd: at its review.
SENT-BACK: sent back from there, being built again."
  (cl-flet ((event (minute type actor &rest fields)
              (append (list :id (format "v%d-%s-%s" minute type (or (plist-get fields :comment) ""))
                            :issue_id "f-1" :event_type type :actor actor
                            :created_at (format "2026-12-18T10:%02d:00Z" minute))
                      (append fields (unless (plist-member fields :old_value) '(:old_value ""))
                              (unless (plist-member fields :new_value) '(:new_value ""))))))
    (list :id "f-1" :title "Lex it" :status "in_progress" :priority 2 :issue_type "task"
          :created_at "2026-12-18T10:00:00Z" :description "The lexer."
          :assignee (if sent-back "ken" "ada")
          :labels (vector "flow:ticket" (if sent-back "build" "review"))
          :events
          (vconcat
           (list (event 0 "created" "sam")
                 (event 0 "label_added" "sam" :comment "Added label: build")
                 (event 0 "label_added" "sam" :comment "Added label: flow:ticket")
                 (event 5 "claimed" "ken" :new_value "{\"assignee\":\"ken\",\"status\":\"in_progress\"}")
                 (event 20 "status_changed" "ken" :new_value "{\"assignee\":\"\",\"status\":\"open\"}")
                 (event 20 "label_added" "ken" :comment "Added label: review")
                 (event 20 "label_removed" "ken" :comment "Removed label: build")
                 (event 25 "claimed" "ada" :new_value "{\"assignee\":\"ada\",\"status\":\"in_progress\"}"))
           (and sent-back
                (list (event 40 "status_changed" "ada" :old_value "{}"
                             :new_value "{\"assignee\":\"ken\",\"status\":\"open\",\"notes\":\"Misses the escapes.\"}")
                      (event 40 "label_added" "ada" :comment "Added label: build")
                      (event 40 "label_removed" "ada" :comment "Removed label: review")
                      (event 45 "claimed" "ken"
                             :new_value "{\"assignee\":\"ken\",\"status\":\"in_progress\"}")))))))

(ert-deftest agent-workspace-app/the-reader-s-flow-in-either-place ()
  "An issue in a flow, read below the list: its Flow section; the issue sent
back and fetched again: its new round there, the cursor on the line it was;
moved to the stage's place (o): there too."
  (skip-unless (require 'agent-workflow-jobs nil t))
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-app "flow"
      (agent-workspace-test-app--crew '("ada" "builder"))
      (agent-workspace-test-app--stand-in-issues (list (agent-workspace-test-app--flow-issue nil)))
      (agent-workspace-test-flows agent-workspace-test-flows--data
        (let* ((agent-workspace-issue-view-place 'below)
               (app (agent-workspace-open t))
               (buffer (agent-workspace--reader-show project "f-1" t))
               (text (lambda () (with-current-buffer buffer
                                  (buffer-substring-no-properties (point-min) (point-max)))))
               (fetched (lambda ()
                          (agent-workspace-test-wait-for
                           (lambda () (and (not (buffer-local-value 'agent-workspace--reader-fetch buffer))
                                           (plist-get (buffer-local-value 'agent-workspace--reader-data buffer) :flow)))))))
          (should (buffer-local-value 'agent-workspace--reader-below buffer))
          (should (funcall fetched))
          (should (string-search "▾ Flow · ticket" (funcall text)))
          (should (string-search "● review" (funcall text)))
          (should-not (string-search "build r2" (funcall text)))
          (with-current-buffer buffer
            (goto-char (point-min))
            (search-forward "The lexer")
            (when-let* ((window (get-buffer-window buffer))) (set-window-point window (point))))
          (agent-workspace-test-app--stand-in-issues (list (agent-workspace-test-app--flow-issue t)))
          (with-current-buffer buffer (agent-workspace-reader-refresh))
          (should (funcall fetched))
          (should (string-search "● build r2" (funcall text)))
          (should (string-search "Misses the" (funcall text)))
          (with-current-buffer buffer
            (when-let* ((window (get-buffer-window buffer))) (goto-char (window-point window)))
            (should (looking-back "The lexer" (line-beginning-position)))
            (agent-workspace-test-frame-size 220 40)
            (agent-workspace-reader-move))
          (should (eq (agent-workspace--app-view app) 'reader))
          (should (string-search "● build r2" (funcall text))))))))

(defun agent-workspace-test-app--reader-header (window)
  "The issue reader's header line in WINDOW, as text (no `format-mode-line'
in batch)."
  (with-selected-window window
    (substring-no-properties (string-replace "%%" "%" (agent-workspace--reader-header)))))

(defun agent-workspace-test-app--reader-issues (commit)
  "The reader's issues, for the stand-in bd: an epic, r-1 in it (ada's,
its history, a note, a comment, blocked by r-2, naming COMMIT), r-2, and
r-3 closed in it."
  `((:id "e-1" :title "The parser" :status "open" :priority 2 :issue_type "epic")
    (:id "r-1" :title "Parse the headers" :status "in_progress" :priority 0 :issue_type "task"
     :assignee "ada" :labels ["build" "parser"] :parent "e-1" :created_by "lena"
     :created_at "2026-12-18T10:00:00Z"
     :description ,(format "Before it, r-2. See http://example.com/x, README.md:1 and %s." commit)
     :acceptance_criteria "- [x] parses\n- reports errors" :notes "ada, 2026-12-18: on it"
     :links [(:type "blocks" :id "r-2")]
     :events [(:id "v1" :issue_id "r-1" :event_type "created" :actor "lena" :created_at "2026-12-18T10:00:00Z"
               :old_value "" :new_value "")
              (:id "v2" :issue_id "r-1" :event_type "label_added" :actor "lena" :created_at "2026-12-18T10:00:01Z"
               :comment "Added label: build" :old_value "" :new_value "")
              (:id "v3" :issue_id "r-1" :event_type "claimed" :actor "ada" :created_at "2026-12-18T10:10:00Z"
               :old_value "" :new_value "{\"assignee\":\"ada\",\"status\":\"in_progress\"}")
              (:id "v4" :issue_id "r-1" :event_type "updated" :actor "ada" :created_at "2026-12-18T10:20:00Z"
               :old_value "" :new_value "{\"notes\":\"ada, 2026-12-18: on it\"}")]
     :comments [(:id "c1" :issue_id "r-1" :author "lena" :text "Looks right" :created_at "2026-12-18T10:30:00Z")])
    (:id "r-2" :title "Lex the headers" :status "open" :priority 2 :issue_type "bug" :labels ["build"])
    (:id "r-3" :title "Read the file" :status "closed" :priority 2 :issue_type "task" :parent "e-1"
     :close_reason "Done" :closed_at "2026-12-18T09:00:00Z")))

(ert-deftest agent-workspace-app/the-reader-s-header-story-links-and-keys ()
  "The reader, in the stage's place: its holder (an agent of the crew), the roles it went
through, its epic's progress; its story, bd's events, its note and its
comment in time order, with names; its branch and links folded to a line,
TAB opening them; an id, a URL, path:line and a commit in its text links,
RET following them (l back, r forward; a click too).  c comments on it,
# asks the lead, e edits it (`agent-workspace-issue-edit-function'), t
gives it, d its branch's changes."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-app "acts"
      (pcase-let ((`(,_ada ,_lena ,tom) (agent-workspace-test-app--crew '("ada" "builder") '("lena" "lead")
                                                                      '("tom" "tester"))))
        (let ((commit (agent-workspace-test-app--git "rev-parse" "HEAD")))
          (write-region "# The parser\n" nil "README.md")
          ;; r-1's branch, a commit main hasn't.
          (agent-workspace-test-app--git "checkout" "-q" "-b" "task/r-1-parse-headers")
          (write-region "headers\n" nil "headers.txt")
          (agent-workspace-test-app--git "add" "headers.txt")
          (agent-workspace-test-app--git "-c" "user.name=Test" "-c" "user.email=test@example.com"
                                         "commit" "-q" "-m" "Parse the headers")
          (agent-workspace-test-app--git "checkout" "-q" "main")
          (agent-workspace-test-app--stand-in-issues (agent-workspace-test-app--reader-issues commit))
          (let* ((agent-workspace-issue-view-place 'stage)
                 (app (agent-workspace-open t))
                 (buffer (agent-workspace--reader-show project "r-1" t))
                 (window (get-buffer-window buffer))
                 (text (lambda () (with-current-buffer buffer (buffer-substring-no-properties (point-min) (point-max)))))
                 (wide (lambda ()
                         ;; A wait gives the batch frame its own size back.
                         (let ((selected (window-buffer (selected-window))))
                           (agent-workspace-test-frame-size 220 40)
                           (agent-workspace-layout app)
                           (select-window (get-buffer-window selected)))
                         (setq window (get-buffer-window buffer))))
                 (fetched (lambda (id)
                            (prog1 (agent-workspace-test-wait-for
                                    (lambda () (and (equal (buffer-local-value 'agent-workspace--reader-id buffer) id)
                                                    (not (buffer-local-value 'agent-workspace--reader-fetch buffer))
                                                    (consp (plist-get (buffer-local-value 'agent-workspace--reader-data
                                                                                          buffer)
                                                                      :issue)))))
                              (funcall wide))))
                 (at (lambda (string)
                       (with-current-buffer buffer
                         (goto-char (point-min))
                         (should (search-forward string nil t))
                         (goto-char (match-beginning 0))
                         (set-window-point window (point))))))
            (should (eq (agent-workspace--app-view app) 'reader))
            (should (funcall fetched "r-1"))
            (let ((header (agent-workspace-test-app--reader-header window)))
              (dolist (part '("r-1" "Parse the headers" "[t task]" "[P0 critical]" "[◐ in progress]"))
                (should (string-search part header))))
            (let ((text (funcall text)))
              (dolist (part '("[build · for the builders] [parser]"
                              "ada · builder"
                              "builder ● ─▶ tester ○ ─▶ closed ○"
                              "epic e-1  The parser  ▰▰▰▱▱▱ 1 of 2"
                              "▾ Acceptance · 1 of 2"
                              "▸ Branch  task/r-1-parse-headers · 1 commit · merges cleanly"
                              "▸ Links  parent e-1 (open) · blocked by r-2 (open)"))
                (should (string-search part text)))
              ;; Its story, in time order, with names.
              (let ((filed (string-match "lena +filed it, labelled build" text))
                    (claimed (string-match "ada +claimed it" text))
                    (noted (string-match "ada +note: ada, 2026-12-18: on it" text))
                    (commented (string-match "lena +comment: Looks right" text)))
                (should (and filed claimed noted commented))
                (should (< filed claimed noted commented))))
            ;; TAB on Links: opened, its row under it; again: folded.
            (select-window window)
            (funcall at "▸ Links")
            (with-current-buffer buffer
              (agent-workspace-reader-fold)
              (should (string-match-p "▾ Links\n +parent +○ e e-1  The parser\n +blocked by +○ b r-2  Lex the headers"
                                      (funcall text)))
              (agent-workspace-reader-fold)
              (should (string-search "▸ Links" (funcall text))))
            ;; Links in its text: an id, a URL, path:line, a commit.
            (let ((opened nil) (shown nil))
              (cl-letf (((symbol-function 'browse-url) (lambda (url &rest _) (push url opened)))
                        ((symbol-function 'pop-to-buffer) (lambda (buffer &rest _) (push buffer shown)))
                        ((symbol-function 'agent-workspace-leave) #'ignore))
                (funcall at "http://example.com/x")
                (with-current-buffer buffer (agent-workspace-reader-follow))
                (should (equal opened '("http://example.com/x")))
                (funcall at "README.md:1")
                (with-current-buffer buffer (agent-workspace-reader-follow))
                (should (equal (buffer-file-name (car shown)) (expand-file-name "README.md" project)))
                (funcall at commit)
                (with-current-buffer buffer
                  (should (equal (get-text-property (point) 'agent-workspace-reader-link) (cons 'commit commit)))
                  (agent-workspace-reader-follow))
                (should (equal (buffer-name (car shown)) (format "*commit %s*" commit)))
                ;; An id: shown here, l back, r forward; a click too.
                (funcall at "r-2. See")
                (with-current-buffer buffer
                  (agent-workspace-reader-click (agent-workspace-test-app--click window (point))))
                (should (funcall fetched "r-2"))
                (with-current-buffer buffer
                  (agent-workspace-reader-back)
                  (should (equal agent-workspace--reader-id "r-1"))
                  (agent-workspace-reader-forward)
                  (should (equal agent-workspace--reader-id "r-2"))
                  (should (string-prefix-p "No issue to go forward to"
                                           (cadr (should-error (agent-workspace-reader-forward) :type 'user-error))))
                  ;; t: r-2, open, given to tom.
                  (let ((given nil))
                    (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "tom"))
                              ((symbol-function 'agent-workspace-give-issue)
                               (lambda (agent id title type) (push (list agent id title type) given) 'now)))
                      (agent-workspace-reader-give))
                    (should (equal given (list (list tom "r-2" "Lex the headers" "bug")))))
                  (agent-workspace-reader-back)
                  (should (equal agent-workspace--reader-id "r-1")))))
            (should (funcall fetched "r-1"))
            (with-current-buffer buffer
              ;; t on r-1, in progress: not given.
              (should (string-match-p "isn.t waiting for anyone"
                                      (cadr (should-error (agent-workspace-reader-give) :type 'user-error))))
              ;; e: nothing set, said how; set, called.
              (let ((agent-workspace-issue-edit-function nil))
                (should (string-match-p "agent-workspace-issue-edit-function"
                                        (cadr (should-error (agent-workspace-reader-edit) :type 'user-error)))))
              (let* ((edited nil)
                     (agent-workspace-issue-edit-function (lambda (id dir) (push (list id dir) edited))))
                (agent-workspace-reader-edit)
                (should (equal edited (list (list "r-1" (agent-workspace--root project))))))
              ;; d: its branch's changes.
              (let ((reviewed nil))
                (cl-letf (((symbol-function 'agent-workspace-review-branch)
                           (lambda (&rest args) (push args reviewed)))
                          ((symbol-function 'agent-workspace-leave) #'ignore))
                  (agent-workspace-reader-review))
                (should (equal reviewed (list (list (agent-workspace--root project) "task/r-1-parse-headers" "ada")))))
              ;; c: a comment, in its story once it's in.
              (agent-workspace-reader-comment "It works")
              (should (agent-workspace-test-wait-for
                       (lambda () (seq-find (lambda (comment) (equal (alist-get 'text comment) "It works"))
                                            (alist-get 'comments (agent-workspace--reader-issue))))))
              (funcall wide)
              (should (string-match-p "comment: It works" (funcall text))))
            ;; #: the lead asked, in the Activity panel's compose line.
            (select-window window)
            (with-current-buffer buffer (agent-workspace-reader-ask))
            (should (equal (with-current-buffer (agent-workspace--compose-buffer project) (buffer-string))
                           "#lena r-1: "))
            (should (eq (window-buffer (selected-window)) (agent-workspace--compose-buffer project)))))))))

(ert-deftest agent-workspace-app/ret-reads-the-issue-below-the-list ()
  "RET on an issue, `agent-workspace-issue-view-place' below (its
default): it read below the list, between it and the minimap, its share
of the column taken from the list, the cursor in it; the stage as it
was.  The same reader as in the stage's place: its header line (id,
badges), its labels, its sections, at its window's width; its keys.  The
list's cursor moving (j, k): it follows, the cursor staying in the list.
Laid out again: still there.  q: closed, the list its rows back, the
cursor in it."
  (should (eq (default-value 'agent-workspace-issue-view-place) 'below))
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-app "below"
      (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
        (agent-workspace-test-app--stand-in-issues agent-workspace-test-app--below)
        (let* ((agent-workspace-minimap t)
               (app (agent-workspace-open t))
               (before (agent-workspace-test-app--left))
               (rows (round (* 0.4 (apply #'+ (mapcar #'cadr before)))))
               (list (agent-workspace-test-app--list project)))
          (should (equal (mapcar #'car before) '("*issues · below*" "*minimap · below*")))
          (with-current-buffer "*issues · below*"
            (setq agent-workspace--issues-data (agent-workspace-test-app--below-data project agent-workspace-test-app--below))
            (agent-workspace--issues-redraw project)
            (select-window list)
            (agent-workspace--issues-goto-id "b-1")
            (set-window-point list (point))
            (agent-workspace-issue-open))
          (let* ((buffer (get-buffer "*issue · below*"))
                 (window (get-buffer-window buffer))
                 (fetched (lambda (id)
                            (prog1 (agent-workspace-test-wait-for
                                    (lambda () (and (equal (buffer-local-value 'agent-workspace--reader-id buffer) id)
                                                    (not (buffer-local-value 'agent-workspace--reader-fetch buffer))
                                                    (not (buffer-local-value 'agent-workspace--reader-soon buffer))
                                                    (consp (plist-get (buffer-local-value 'agent-workspace--reader-data
                                                                                          buffer)
                                                                      :issue)))))
                              ;; The wait gave the batch frame its own size back.
                              (let ((selected (window-buffer (selected-window))))
                                (agent-workspace-test-frame-size 220 40)
                                (agent-workspace-layout app)
                                (select-window (get-buffer-window selected)))
                              (setq window (get-buffer-window buffer)
                                    list (agent-workspace-test-app--list project))))))
            ;; Below the list, its share of the column from the list; the stage as it was.
            (should (eq (agent-workspace--app-view app) 'stage))
            (should (eq (selected-window) window))
            (should (eq (window-parameter window 'window-side) 'left))
            (should (equal (agent-workspace-test-app--left)
                           `(("*issues · below*" ,(- (cadr (car before)) rows))
                             ("*issue · below*" ,rows)
                             ,(cadr before))))
            (should (get-buffer-window (agent-workspace-agent-buffer ada)))
            (should (funcall fetched "b-1"))
            ;; The same reader: its header line, labels, sections, keys.
            (with-current-buffer buffer
              (should buffer-read-only)
              (let ((header (agent-workspace-test-app--reader-header window)))
                (dolist (part '("b-1" "[f feature]" "[P1 high]" "[○ open]"))
                  (should (string-search part header))))
              (let ((text (buffer-substring-no-properties (point-min) (point-max))))
                (dolist (part '("Build the lexer" "[build · for the builders] [lexer]" "▾ Description"
                                "The lexer, so the parser has tokens." "▾ Design" "▾ Acceptance · 1 of 2"
                                "□ It lexes every file of the tests." "▾ Notes" "▾ Story" "filed it"))
                  (should (string-search part text)))
                ;; As wide as its window allows.
                (should (<= (apply #'max (mapcar #'string-width (split-string text "\n")))
                            (window-body-width window))))
              (pcase-dolist (`(,key . ,command)
                             '(("n" . agent-workspace-reader-next) ("l" . agent-workspace-reader-back)
                               ("TAB" . agent-workspace-reader-fold) ("RET" . agent-workspace-reader-follow)
                               ("c" . agent-workspace-reader-comment) ("t" . agent-workspace-reader-give)
                               ("e" . agent-workspace-reader-edit) ("o" . agent-workspace-reader-move)
                               ("q" . agent-workspace-reader-quit)))
                (should (eq (key-binding (kbd key)) command))))
            ;; The list's cursor on b-2: the reader follows it, the cursor in the list.
            (select-window list)
            (with-current-buffer "*issues · below*"
              (agent-workspace--issues-goto-id "b-2")
              (set-window-point list (point))
              (agent-workspace--issues-moved))
            (should (eq (selected-window) list))
            (should (equal (buffer-local-value 'agent-workspace--reader-id buffer) "b-2"))
            (should (funcall fetched "b-2"))
            (should (string-search "b-2" (agent-workspace-test-app--reader-header window)))
            ;; Laid out again: still there.
            (agent-workspace-layout app)
            (should (equal (mapcar #'car (agent-workspace-test-app--left))
                           '("*issues · below*" "*issue · below*" "*minimap · below*")))
            ;; q: closed, the list its rows back, the cursor where RET was pressed.
            (select-window (get-buffer-window buffer))
            (with-current-buffer buffer
              (agent-workspace-reader-quit))
            (should (eq (agent-workspace--app-view app) 'stage))
            (should-not (get-buffer-window buffer))
            (should (agent-workspace-test-app--left-back project))
            (should (eq (window-buffer (selected-window)) (get-buffer "*issues · below*")))))))))

(ert-deftest agent-workspace-app/o-moves-the-issue-between-its-places ()
  "o in the issue read below the list: the same issue in the stage's
place, the cursor in it, the list its rows back.  o again: below the
list, the stage back.  Moved, the issues opened after it are read there:
q, then RET on another, in the stage's place.  A frame too low for it
below the list: RET reads it in the stage's place, saying so; o there
says why it doesn't move."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-app "move"
      (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
        (agent-workspace-test-app--stand-in-issues agent-workspace-test-app--below)
        (let* ((app (agent-workspace-open t))
               (open (lambda (id)
                       (let ((list (agent-workspace-test-app--list project)))
                         (select-window list)
                         (with-current-buffer (window-buffer list)
                           (agent-workspace--issues-goto-id id)
                           (set-window-point list (point))
                           (agent-workspace-issue-open)))))
               (left (lambda () (mapcar #'car (agent-workspace-test-app--left))))
               (stage (lambda () (get-buffer-window (agent-workspace-agent-buffer ada)))))
          (with-current-buffer "*issues · move*"
            (setq agent-workspace--issues-data (agent-workspace-test-app--below-data project agent-workspace-test-app--below))
            (agent-workspace--issues-redraw project))
          (funcall open "b-1")
          (let ((buffer (get-buffer "*issue · move*")))
            (should (equal (funcall left) '("*issues · move*" "*issue · move*")))
            (should (funcall stage))
            ;; o: in the stage's place, the same issue, the cursor in it.
            (with-current-buffer buffer
              (agent-workspace-reader-move))
            (should (eq (agent-workspace--app-view app) 'reader))
            (should (eq (window-buffer (selected-window)) buffer))
            (should-not (window-parameter (selected-window) 'window-side))
            (should (equal (funcall left) '("*issues · move*")))
            (should-not (funcall stage))
            (should (equal (buffer-local-value 'agent-workspace--reader-id buffer) "b-1"))
            ;; o again: below the list, the stage back, the cursor in it.
            (with-current-buffer buffer
              (agent-workspace-reader-move))
            (should (eq (agent-workspace--app-view app) 'stage))
            (should (equal (funcall left) '("*issues · move*" "*issue · move*")))
            (should (eq (window-buffer (selected-window)) buffer))
            (should (funcall stage))
            ;; Moved to the stage's place, then closed: RET on another reads it there.
            (with-current-buffer buffer
              (agent-workspace-reader-move)
              (agent-workspace-reader-quit))
            (should (eq (agent-workspace--app-view app) 'stage))
            (should-not (get-buffer-window buffer))
            (should (eq (window-buffer (selected-window)) (get-buffer "*issues · move*")))
            (funcall open "b-2")
            (should (eq (agent-workspace--app-view app) 'reader))
            (should (eq (window-buffer (selected-window)) buffer))
            (should (equal (buffer-local-value 'agent-workspace--reader-id buffer) "b-2"))
            ;; Back below the list for the next, closed.
            (with-current-buffer buffer
              (agent-workspace-reader-move)
              (agent-workspace-reader-quit))
            (should (equal (funcall left) '("*issues · move*")))
            ;; A frame too low for it below the list: in the stage's place, saying so.
            (agent-workspace-test-frame-size 220 12)
            (agent-workspace-layout app)
            (let ((said nil))
              (cl-letf (((symbol-function 'message)
                         (lambda (format &rest args)
                           (when format (push (apply #'format-message format args) said)))))
                (funcall open "b-1"))
              (should (seq-find (lambda (text) (string-prefix-p "No room below the issue list" text)) said)))
            (should (eq (agent-workspace--app-view app) 'reader))
            (should (eq (window-buffer (selected-window)) buffer))
            (with-current-buffer buffer
              (should (string-prefix-p "No room below the issue list"
                                       (cadr (should-error (agent-workspace-reader-move) :type 'user-error)))))
            (should (eq (agent-workspace--app-view app) 'reader))))))))

(ert-deftest agent-workspace-app/a-reader-with-no-place-follows-the-option ()
  "A reader with no place recorded (`agent-workspace--reader-where' nil:
not moved yet, or made before the package was loaded again): RET reads
the issue where `agent-workspace-issue-view-place' says, below the list
for `below', in the stage's place for `stage'.  o moves it all the same,
and the issues opened after it are read where it moved it, whatever the
option says."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-app "noplace"
      (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
        (agent-workspace-test-app--stand-in-issues agent-workspace-test-app--below)
        (let* ((app (agent-workspace-open t))
               (buffer (agent-workspace--reader-buffer project))
               (open (lambda (id)
                       (let ((list (agent-workspace-test-app--list project)))
                         (select-window list)
                         (with-current-buffer (window-buffer list)
                           (agent-workspace--issues-goto-id id)
                           (set-window-point list (point))
                           (agent-workspace-issue-open)))))
               (quit (lambda ()
                       (with-current-buffer buffer
                         (agent-workspace-reader-quit))))
               (left (lambda () (mapcar #'car (agent-workspace-test-app--left))))
               (stage (lambda () (get-buffer-window (agent-workspace-agent-buffer ada)))))
          (should (eq agent-workspace-issue-view-place 'below))
          (with-current-buffer "*issues · noplace*"
            (setq agent-workspace--issues-data (agent-workspace-test-app--below-data project agent-workspace-test-app--below))
            (agent-workspace--issues-redraw project))
          (with-current-buffer buffer
            (setq agent-workspace--reader-where nil))
          ;; The option `below': below the list, the stage as it was.
          (funcall open "b-1")
          (should (eq (agent-workspace--app-view app) 'stage))
          (should (equal (funcall left) '("*issues · noplace*" "*issue · noplace*")))
          (should (funcall stage))
          (funcall quit)
          ;; The option `stage': in the stage's place.
          (let ((agent-workspace-issue-view-place 'stage))
            (funcall open "b-2")
            (should (eq (agent-workspace--app-view app) 'reader))
            (should (eq (window-buffer (selected-window)) buffer))
            (should (equal (funcall left) '("*issues · noplace*")))
            (should-not (funcall stage))
            (funcall quit))
          ;; o: in the stage's place, and the next read there, the option `below'.
          (funcall open "b-1")
          (with-current-buffer buffer
            (agent-workspace-reader-move))
          (should (eq (agent-workspace--app-view app) 'reader))
          (funcall quit)
          (funcall open "b-2")
          (should (eq (agent-workspace--app-view app) 'reader))
          (should (eq (window-buffer (selected-window)) buffer))
          (should (equal (buffer-local-value 'agent-workspace--reader-id buffer) "b-2"))
          ;; o again: below the list, and the next read there, the option `stage'.
          (with-current-buffer buffer
            (agent-workspace-reader-move))
          (funcall quit)
          (let ((agent-workspace-issue-view-place 'stage))
            (funcall open "b-1"))
          (should (eq (agent-workspace--app-view app) 'stage))
          (should (equal (funcall left) '("*issues · noplace*" "*issue · noplace*")))
          (should (funcall stage)))))))

(ert-deftest agent-workspace-app/the-reader-killed-closes-as-q ()
  "The issue reader killed (C-x k, any `kill-buffer'): closed as q closes
it, the cursor where RET was.  Below the list: the list its rows back, the
stage as it was.  In the stage's place: the stage back; RET again reads an
issue there, anew.  Read from the branches (b): the branches back.  b from
it, then it killed: the branches' q gives the stage back, not an empty
reader.  Killed while the app isn't shown: nothing laid out where you
are, the stage there as it's shown again."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-app "killed"
      (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
        (agent-workspace-test-app--stand-in-issues agent-workspace-test-app--below)
        (let* ((agent-workspace-minimap t)
               (app (agent-workspace-open t))
               (issues (get-buffer "*issues · killed*"))
               (before (agent-workspace-test-app--left))
               (left (mapcar #'car before))
               (open (lambda (id)
                       (let ((list (agent-workspace-test-app--list project)))
                         (select-window list)
                         (with-current-buffer issues
                           (agent-workspace--issues-goto-id id)
                           (set-window-point list (point))
                           (agent-workspace-issue-open)))
                       (get-buffer "*issue · killed*")))
               ;; C-x k in it, then what Emacs runs after the command.
               (kill (lambda (buffer)
                       (select-window (get-buffer-window buffer))
                       (with-current-buffer buffer
                         (kill-current-buffer))
                       (agent-workspace-test-due-timers)
                       (should-not (buffer-live-p buffer))))
               (stage (lambda () (get-buffer-window (agent-workspace-agent-buffer ada)))))
          (with-current-buffer issues
            (setq agent-workspace--issues-data (agent-workspace-test-app--below-data project agent-workspace-test-app--below))
            (agent-workspace--issues-redraw project))
          ;; Below the list: the list its rows back, the cursor in it.
          (funcall kill (funcall open "b-1"))
          (should (eq (agent-workspace--app-view app) 'stage))
          (should (equal (agent-workspace-test-app--left) before))
          (should (funcall stage))
          (should (eq (window-buffer (selected-window)) issues))
          (let ((agent-workspace-issue-view-place 'stage))
            ;; In the stage's place: the stage back, the cursor in the list.
            (funcall kill (funcall open "b-1"))
            (should (eq (agent-workspace--app-view app) 'stage))
            (should (funcall stage))
            (should (equal (mapcar #'car (agent-workspace-test-app--left)) left))
            (should (eq (window-buffer (selected-window)) issues))
            ;; RET again: read there, anew.
            (let ((buffer (funcall open "b-2")))
              (should (eq (agent-workspace--app-view app) 'reader))
              (should (eq (window-buffer (selected-window)) buffer))
              (should (equal (buffer-local-value 'agent-workspace--reader-id buffer) "b-2"))
              (funcall kill buffer))
            ;; Read from the branches: the branches back, the cursor in the list.
            (agent-workspace-branches)
            (funcall kill (funcall open "b-1"))
            (should (eq (agent-workspace--app-view app) 'branches))
            (should (get-buffer-window (agent-workspace--branches-find project)))
            (should (eq (window-buffer (selected-window)) issues))
            (with-current-buffer (agent-workspace--branches-find project)
              (agent-workspace-branches-quit))
            ;; b from it, then it killed: nothing laid out; the branches' q,
            ;; the stage back.
            (let ((buffer (funcall open "b-1")))
              (select-window (get-buffer-window buffer))
              (agent-workspace-branches)
              (let ((windows (agent-workspace-test-app--windows)))
                (kill-buffer buffer)
                (agent-workspace-test-due-timers)
                (should (equal (agent-workspace-test-app--windows) windows))))
            (should (eq (agent-workspace--app-view app) 'branches))
            (with-current-buffer (agent-workspace--branches-find project)
              (agent-workspace-branches-quit))
            (should (eq (agent-workspace--app-view app) 'stage))
            (should (funcall stage))
            (should-not (get-buffer "*issue · killed*"))
            ;; Killed while the app isn't shown: nothing laid out where you
            ;; are; shown again, the stage.
            (let ((buffer (funcall open "b-1")))
              (agent-workspace-leave t)
              (let ((windows (agent-workspace-test-app--windows)))
                (kill-buffer buffer)
                (agent-workspace-test-due-timers)
                (should (equal (agent-workspace-test-app--windows) windows))
                (should-not (agent-workspace-frame-p))))
            (should (eq (agent-workspace--app-view app) 'stage))
            (agent-workspace-open t)
            (should (funcall stage))
            (should-not (get-buffer "*issue · killed*"))))))))

(ert-deftest agent-workspace-app/the-issues-types-in-the-gui ()
  "In the GUI, an issue's type is the Beads panel's icon, in its colour,
one column before its id; its word on hover; a type with no icon a dim ·."
  (agent-workspace-test-app "types-gui"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (skip-unless (require 'nerd-icons nil t))
    (cl-letf (((symbol-function 'agent-workspace--graphic-p) #'always)
              ;; Its font installed (batch Emacs has none).
              ((symbol-function 'agent-workspace--nerd-font-p) #'always))
      (let ((rows (agent-workspace-test-app--rows project agent-workspace-test-app--typed)))
        (pcase-dolist (`(,id ,icon ,face) '(("t-2" "nf-cod-sparkle" success) ("t-3" "nf-cod-checklist" font-lock-function-name-face)
                                           ("t-4" "nf-cod-tools" shadow) ("t-5" "nf-cod-law" font-lock-type-face)
                                           ("t-8" "nf-cod-bug" error) ("t-0" "nf-cod-checklist" shadow)))
          (let ((row (cdr (assoc id rows))))
            (should (equal (substring-no-properties row 4 5) (substring-no-properties (nerd-icons-codicon icon))))
            (should (memq face (ensure-list (get-text-property 4 'face row))))
            (should (string-prefix-p (concat " " id " ") (substring-no-properties row 5)))))
        (should (equal (agent-workspace-test-app--type-at (cdr (assoc "t-6" rows))) '("·" shadow "spike")))
        (should (equal (get-text-property 4 'help-echo (cdr (assoc "t-8" rows))) "bug"))
        ;; The epic's icon, as the Beads panel's.
        (should (equal (substring-no-properties (agent-workspace-type-glyph "epic"))
                       (substring-no-properties (nerd-icons-codicon "nf-cod-milestone"))))))))

(ert-deftest agent-workspace-app/drawn-for-its-own-frame ()
  "A GUI frame and a terminal one on one Emacs: the app is drawn for the
frame of the window showing it, whichever is selected as it's redrawn (a
timer, a process): its issue list's types icons there, letters in the
terminal (doom-pbk.81)."
  (agent-workspace-test-app "frames"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (skip-unless (require 'nerd-icons nil t))
    (let* ((issues (agent-workspace--issues-buffer project))
           (list-window (get-buffer-window issues))
           (window-frame-real (symbol-function 'window-frame))
           (graphic-real (symbol-function 'display-graphic-p))
           (type-at (lambda (id)
                      (with-current-buffer issues
                        (agent-workspace--issues-goto-id id)
                        (buffer-substring-no-properties (+ (line-beginning-position) 4)
                                                        (+ (line-beginning-position) 5))))))
      (with-current-buffer issues
        (setq agent-workspace--issues-data (agent-workspace--issues-parse project agent-workspace-test-app--typed)))
      ;; The issue list's window in a GUI frame, the selected one a terminal.
      (cl-letf (((symbol-function 'window-frame)
                 (lambda (&optional window)
                   (if (eq (or window (selected-window)) list-window) 'gui (funcall window-frame-real window))))
                ((symbol-function 'display-graphic-p)
                 (lambda (&optional frame) (if (eq frame 'gui) t (funcall graphic-real frame))))
                ((symbol-function 'agent-workspace--nerd-font-p) #'always))
        (should-not (display-graphic-p))
        (agent-workspace--issues-redraw project)
        (should (equal (funcall type-at "t-8") (substring-no-properties (nerd-icons-codicon "nf-cod-bug")))))
      ;; In the terminal, as it is: a letter.
      (agent-workspace--issues-redraw project)
      (should (equal (funcall type-at "t-8") "b")))))

(ert-deftest agent-workspace-app/no-nerd-font-plain-glyphs ()
  "In the GUI without the nerd icons' font (Linux's default): the plain
glyphs, as in a terminal (no box of a missing glyph), lined up as theirs
\(doom-pbk.76)."
  (skip-unless (require 'nerd-icons nil t))
  (let ((agent-workspace--nerd-font 'unknown)
        (asked nil))
    (cl-letf (((symbol-function 'agent-workspace--graphic-p) #'always)
              ((symbol-function 'find-font) (lambda (spec &rest _) (push (font-get spec :family) asked) nil)))
      (should (equal (substring-no-properties (agent-workspace-glyph 'hand))
                     (let ((agent-workspace--nerd-font nil))
                       (cl-letf (((symbol-function 'agent-workspace--graphic-p) #'ignore))
                         (substring-no-properties (agent-workspace-glyph 'hand))))))
      (should (= (string-width (agent-workspace-glyph 'hand)) 2))
      (should (equal (substring-no-properties (agent-workspace-type-glyph "bug")) "b"))
      ;; Looked for once.
      (agent-workspace-glyph 'done)
      (should (= (length asked) 1)))
    ;; With it: its icons.
    (let ((agent-workspace--nerd-font t))
      (cl-letf (((symbol-function 'agent-workspace--graphic-p) #'always))
        (should (equal (substring-no-properties (agent-workspace-type-glyph "bug"))
                       (substring-no-properties (nerd-icons-codicon "nf-cod-bug"))))))))

(ert-deftest agent-workspace-app/a-glyph-before-its-figure ()
  "A glyph before a figure (the tally's counts, a panels' badge): touching
it in a terminal, \"✓1\"; in the GUI its blank kept, the gap after a nerd
icon wider than its column (it touched the figure, doom-pbk.225)."
  (let ((agent-workspace--nerd-font nil)
        (agents (list (agent-workspace--make-agent :name "ada" :role "builder" :colour "blue" :state 'working)
                      (agent-workspace--make-agent :name "ken" :role "builder" :colour "green" :state 'done))))
    (dolist (gui '(nil t))
      (cl-letf (((symbol-function 'agent-workspace--graphic-p) (lambda () gui)))
        (should (equal (agent-workspace--glyph-figure "✓ " "12") (if gui "✓ 12" "✓12")))
        ;; Two columns already, no blank: as it is.
        (should (equal (agent-workspace--glyph-figure "日" "2") "日2"))
        (should (equal (substring-no-properties (agent-workspace-tally agents))
                       (if gui "▶ 1 ✓ 1" "▶1 ✓1")))
        (should (memq 'success (ensure-list (get-text-property (1- (length (agent-workspace-tally agents)))
                                                               'face (agent-workspace-tally agents)))))))))

(ert-deftest agent-workspace-app/waiting-counts-as-working ()
  "An agent waiting on its background work after its turn counts as working
in the crew's tally: the issue list's header line, the mode line's tally
elsewhere (all of it); its bar still says what it waits on."
  (agent-workspace-test-app "waiting-tally"
    (pcase-let ((agent-workspace--nerd-font nil)
                (`(,ada ,ken ,rex) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder")
                                                                   '("rex" "reviewer"))))
      (setf (agent-workspace-agent-state ada) 'working
            (agent-workspace-agent-state rex) 'done)
      (puthash ken (list :commands 1 :after 'done) agent-workspace--background)
      (setf (agent-workspace-agent-state ken) 'waiting)
      (should (equal (substring-no-properties (agent-workspace-tally (agent-workspace-agents project))) "▶2 ✓1"))
      (agent-workspace-open t)
      (with-selected-window (agent-workspace-test-app--issues-window project)
        (should (string-match-p " ▶2 ✓1 \\'" (substring-no-properties (agent-workspace--issues-header)))))
      (agent-workspace-leave t)
      (let ((agent-workspace-mode-line-tally 'all))
        (should (equal (substring-no-properties (agent-workspace--tally-mode-line)) " ▶2 ✓1 ")))
      ;; What it waits on.
      (should (equal (substring-no-properties (agent-workspace-state-words ken)) "1 command"))
      (should (equal (agent-workspace-state-text ken) "waiting on 1 command"))
      (agent-workspace--background-forget ken))))

(defun agent-workspace-test-app--bd-json (&rest issues)
  "ISSUES, plists of bd's fields, as bd's JSON answer reads."
  (mapcar (lambda (issue)
            (cl-loop for (key value) on issue by #'cddr
                     collect (cons (intern (substring (symbol-name key) 1)) value)))
          issues))

(defconst agent-workspace-test-app--epics
  (list :all (agent-workspace-test-app--bd-json
              '(:id "e-1" :title "Agent workspace: enhancements" :status "open" :issue_type "epic")
              '(:id "e-2" :title "Modules: each one used" :status "open" :issue_type "epic")
              '(:id "e-3" :title "Investigations" :status "open" :issue_type "epic")
              '(:id "e-4" :title "Nothing ready in it" :status "open" :issue_type "epic")
              '(:id "w-1" :title "On it" :status "in_progress" :assignee "ada" :issue_type "task" :parent "e-1"
                :labels ["build"])
              '(:id "b-1" :title "A bug, a title long enough to need two rows under its epic" :status "open"
                :priority 2 :issue_type "bug" :parent "e-1" :labels ["build"])
              '(:id "b-2" :title "Sparkles" :status "open" :priority 1 :issue_type "feature" :parent "e-2"
                :labels ["build"])
              '(:id "b-3" :title "Later" :status "open" :priority 3 :issue_type "task" :parent "e-1" :labels ["build"])
              '(:id "b-4" :title "A subtask" :status "open" :priority 2 :issue_type "task" :parent "w-1"
                :labels ["build"])
              '(:id "b-5" :title "Loose" :status "open" :priority 2 :issue_type "bug" :labels ["build"])
              '(:id "b-6" :title "Its epic closed" :status "open" :priority 2 :issue_type "bug" :parent "e-0"
                :labels ["build"])
              '(:id "i-1" :title "Why" :status "open" :priority 2 :issue_type "task" :parent "e-3"
                :labels ["investigation"])
              '(:id "a-1" :title "Docs" :status "open" :priority 2 :issue_type "chore")
              '(:id "x-1" :title "Waits" :status "open" :issue_type "task" :parent "e-4"
                :dependencies [((type . "blocks") (depends_on_id . "b-1"))]))
        :ready (agent-workspace-test-app--bd-json '(:id "b-1") '(:id "b-2") '(:id "b-3") '(:id "b-4") '(:id "b-5") '(:id "b-6")
                                   '(:id "i-1") '(:id "a-1") '(:id "e-1"))
        :done (agent-workspace-test-app--bd-json '(:id "d-1" :title "Set up" :status "closed" :issue_type "task" :parent "e-1"
                                         :assignee "ada" :closed_at "2026-01-01T10:00:00Z")))
  "What bd answers, issues of epics, for the epics' tests: e-2's issue a P1,
b-4 a subtask (of w-1, in progress, of e-1), b-6's epic closed, e-4 with
nothing ready.")

(defun agent-workspace-test-app--text (lines)
  "LINES as text, each its right end trimmed."
  (mapcar (lambda (line) (string-trim-right (substring-no-properties line))) lines))

(ert-deftest agent-workspace-app/the-issues-by-epic ()
  "READY's role groups split by epic: each epic's heading (its icon, the
epic type's; its id; its title; how many of its issues the group has), its
issues under it 2 columns further in (their type column, their wrapped
second row too); epics by their first issue (a P1 brings one up), issues by
priority; a subtask under its nearest epic; none open, under \"no epic\",
last; a group with no epic as it was; an epic with nothing ready not shown.
IN PROGRESS, BLOCKED and DONE TODAY not split so. A narrow list cuts an
epic's title with …."
  (agent-workspace-test-app "epics"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (let* ((data (agent-workspace--issues-parse project agent-workspace-test-app--epics))
           (lines (agent-workspace--issues-lines project data 49))
           (text (agent-workspace-test-app--text lines)))
      (should (equal (seq-take (member " ▾ READY (8)" text) 18)
                     '(" ▾ READY (8)"
                       "  ⚙ builders  6"
                       "    e e-2 Modules: each one used 1"
                       "      f b-2 Sparkles P1"
                       "    e e-1 Agent workspace: enhancements 3"
                       "      b b-1 A bug, a title long enough to need"
                       "            two rows under its epic"
                       "      t b-4 A subtask"
                       "      t b-3 Later"
                       "    no epic 2"
                       "      b b-5 Loose"
                       "      b b-6 Its epic closed"
                       "  ⌕ investigators  1  nobody in the crew takes these"
                       "    e e-3 Investigations 1"
                       "      t i-1 Why"
                       "  for any role  1"
                       "    c a-1 Docs"
                       "")))
      ;; The rest as it was: no epic's heading, the type at column 4.
      (should (member " ▌A t w-1 On it" text))
      (should (member "    t x-1 Waits b-1" text))
      (should (member " ▌A t d-1 Set up ada" (mapcar (lambda (line) (replace-regexp-in-string " [0-9]+h\\'" "" line)) text)))
      (should-not (seq-some (lambda (line) (string-search "e-4" line)) text))
      ;; A heading carries its epic and its role; the type's look, the epic's.
      (let ((heading (seq-find (lambda (line) (string-search "e-1 Agent" line)) lines)))
        (should (equal (get-text-property 0 'agent-workspace-epic heading) '(:id "e-1" :title "Agent workspace: enhancements")))
        (should (equal (get-text-property 0 'agent-workspace-role heading) "builder"))
        (should-not (get-text-property 0 'agent-workspace-issue heading))
        (should (equal (agent-workspace-test-app--type-at heading) '("e" font-lock-constant-face "epic"))))
      ;; Narrow: the epic's title cut with ….
      (let ((narrow (agent-workspace-test-app--text (agent-workspace--issues-lines project data 34))))
        ;; A column between it and its count (doom-pbk.84).
        (should (member "    e e-1 Agent workspace: e… 3" narrow))
        (should (member "  ⚙ builders  6" narrow))))))

(ert-deftest agent-workspace-app/the-issues-section-counts ()
  "A section's heading: its name, then its count in parentheses, open or
folded, nothing on its right, in a terminal and in the GUI.  A role
group's heading and an epic's keep theirs where they were."
  (agent-workspace-test-app "section-counts"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (let ((data (agent-workspace--issues-parse project agent-workspace-test-app--epics)))
      (dolist (gui '(nil t))
        (cl-letf (((symbol-function 'agent-workspace--graphic-p) (lambda () gui)))
          (let* ((lines (agent-workspace--issues-lines project data 49 '(done)))
                 (headings (seq-filter (lambda (line) (get-text-property 0 'agent-workspace-section line)) lines)))
            (should (equal (mapcar #'substring-no-properties headings)
                           '(" ▾ IN PROGRESS (1)" " ▾ READY (8)" " ▾ BLOCKED (1)" " ▸ DONE TODAY (1)")))
            (dolist (heading headings)
              (should-not (text-property-not-all 0 (length heading) 'display nil heading)))
            (let ((text (agent-workspace-test-app--text lines)))
              (should (seq-some (lambda (line) (string-suffix-p " builders  6" line)) text))
              (should (seq-some (lambda (line) (string-suffix-p " e-1 Agent workspace: enhancements 3" line)) text)))))))))

(ert-deftest agent-workspace-app/nothing-after-the-edge-in-the-gui ()
  "In the GUI a line's right part ends at the window's edge, nothing after
it: its blank at its end the line's last glyph, a stretch to the edge.  A
glyph after one that reaches the edge, a stretch of no width too, makes
Emacs show its truncation arrow in the right fringe: the issue list's
headings had it, nothing cut (doom-pbk.201)."
  (agent-workspace-test-app "edge-gui"
    (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
      (cl-letf (((symbol-function 'agent-workspace--graphic-p) #'always))
        (cl-flet ((ends-at-the-edge (line)
                    ;; Its last glyph a stretch to the edge; before it a
                    ;; glyph, or the stretch placing the right part (a
                    ;; right part all blank), never a blank of its own.
                    (let ((last (1- (length line))))
                      (should (equal (get-text-property last 'display line) '(space :align-to right)))
                      (should (or (get-text-property (1- last) 'display line)
                                  (not (memq (aref line (1- last)) '(?\s ?\t))))))))
          ;; Its right part placed as before, its width short of the edge.
          (let* ((line (agent-workspace--at-right " ▾ READY" "4 " 47))
                 (at (next-single-property-change 0 'display line)))
            (should (equal (get-text-property at 'display line)
                           `(space :align-to (- right (,(string-pixel-width "4 "))))))
            (should (equal (substring-no-properties line (1+ at)) "4 "))
            (ends-at-the-edge line))
          ;; No blank at its end: nothing after it.
          (let ((line (agent-workspace--at-right "CREW" "where now" 47)))
            (should (string-suffix-p "where now" line))
            (should-not (get-text-property (1- (length line)) 'display line)))
          ;; The issue list's epics' headings (a section's has nothing on its
          ;; right).
          (let ((headings (seq-filter (lambda (line) (get-text-property 0 'agent-workspace-epic line))
                                      (agent-workspace--issues-lines
                                       project (agent-workspace--issues-parse project agent-workspace-test-app--epics)
                                       49))))
            (should (length> headings 2))
            (mapc #'ends-at-the-edge headings))
          ;; An agent's bar and its pane's header line: to the edge in its tint.
          (dolist (line (list (agent-workspace-line ada 80 nil t) (agent-workspace-line ada 80 t nil)))
            (ends-at-the-edge line)
            (should (seq-some (lambda (face) (and (consp face) (plist-get face :background)))
                              (let ((face (get-text-property (1- (length line)) 'face line)))
                                (if (and (consp face) (keywordp (car face))) (list face) (ensure-list face)))))))))))

(defconst agent-workspace-test-app--leads
  (list :all (agent-workspace-test-app--bd-json
              '(:id "e-1" :title "Agent workspace: enhancements" :status "open" :issue_type "epic")
              '(:id "e-2" :title "Modules: each one used" :status "open" :issue_type "epic")
              '(:id "e-3" :title "A lead of thirty-one characters: x" :status "open" :issue_type "epic")
              '(:id "w-1" :title "Agent workspace: on it" :status "in_progress" :assignee "ada" :issue_type "task"
                :parent "e-1" :labels ["build"])
              '(:id "b-1" :title "Agent workspace: a bug, a title long enough to need two rows" :status "open"
                :priority 2 :issue_type "bug" :parent "e-1" :labels ["build"])
              '(:id "b-2" :title "Agent workspace: a subtask" :status "open" :priority 2 :issue_type "task"
                :parent "w-1" :labels ["build"])
              '(:id "b-3" :title "Agent workspace: " :status "open" :priority 2 :issue_type "task" :parent "e-1"
                :labels ["build"])
              '(:id "b-4" :title "Agent workspace: another epic's" :status "open" :priority 2 :issue_type "task"
                :parent "e-2" :labels ["build"])
              '(:id "b-5" :title "A lead of thirty-one characters: y" :status "open" :priority 2 :issue_type "task"
                :parent "e-3" :labels ["build"])
              '(:id "b-6" :title "Agent workspace: no epic" :status "open" :priority 2 :issue_type "task"
                :labels ["build"])
              '(:id "b-7" :title "Docs: its keys" :status "open" :priority 2 :issue_type "task" :parent "e-0"
                :labels ["build"])
              '(:id "b-8" :title "Lost: its epic not fetched" :status "open" :priority 2 :issue_type "task"
                :parent "e-9" :labels ["build"])
              '(:id "x-1" :title "Agent workspace: waits" :status "open" :issue_type "task" :parent "e-1"
                :dependencies [((type . "blocks") (depends_on_id . "b-1"))]))
        :ready (agent-workspace-test-app--bd-json '(:id "b-1") '(:id "b-2") '(:id "b-3") '(:id "b-4") '(:id "b-5")
                                                  '(:id "b-6") '(:id "b-7") '(:id "b-8"))
        :done (agent-workspace-test-app--bd-json
               '(:id "d-1" :title "Agent workspace: set up" :status "closed" :issue_type "task" :parent "e-1"
                 :assignee "ada" :closed_at "2026-01-01T10:00:00Z")
               '(:id "e-0" :title "Docs: the app" :status "closed" :issue_type "epic" :assignee "ada"
                 :closed_at "2026-01-01T09:00:00Z")))
  "What bd answers, issues whose titles share their epic's lead or not: b-2
a subtask (of w-1, of e-1), b-3 nothing after the lead, b-4 another epic's
lead, b-5 a lead over 30 characters, b-6 of no epic, b-7's epic closed
today, b-8's not fetched.")

(ert-deftest agent-workspace-app/the-issues-without-their-epic-s-lead ()
  "An issue's title drawn without the lead it shares with its epic's (its
epic's title up to its first \": \", 30 characters at most), in every
section: under its epic's heading, in progress, blocked, done today; a
subtask's of its nearest epic; with its epic not open, its parent's when
fetched. As it was: nothing left after the lead, another lead, one too
long, no epic, its parent not fetched. Wrapped as before; the issue's own
title whole (doom-pbk.200)."
  (agent-workspace-test-app "leads"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (let* ((data (agent-workspace--issues-parse project agent-workspace-test-app--leads))
           (lines (agent-workspace--issues-lines project data 49))
           (text (agent-workspace-test-app--text lines)))
      (should (equal (seq-take (member " ▾ READY (8)" text) 16)
                     '(" ▾ READY (8)"
                       "  ⚙ builders  8"
                       "    e e-1 Agent workspace: enhancements 3"
                       "      b b-1 a bug, a title long enough to need"
                       "            two rows"
                       "      t b-2 a subtask"
                       "      t b-3 Agent workspace:"
                       "    e e-2 Modules: each one used 1"
                       "      t b-4 Agent workspace: another epic's"
                       "    e e-3 A lead of thirty-one characters: x 1"
                       "      t b-5 A lead of thirty-one characters: y"
                       "    no epic 3"
                       "      t b-6 Agent workspace: no epic"
                       "      t b-7 its keys"
                       "      t b-8 Lost: its epic not fetched"
                       "")))
      (should (member " ▌A t w-1 on it" text))
      (should (member "    t x-1 waits b-1" text))
      (let ((done (mapcar (lambda (line) (replace-regexp-in-string " [0-9]+h\\'" "" line)) text)))
        (should (member " ▌A t d-1 set up ada" done))
        (should (member " ▌A e e-0 Docs: the app ada" done)))
      ;; Only drawn so: the issue keeps its title, given to an agent whole.
      (let ((row (seq-find (lambda (line) (string-search "b-1 a bug" line)) lines)))
        (should (equal (plist-get (get-text-property 0 'agent-workspace-issue row) :title)
                       "Agent workspace: a bug, a title long enough to need two rows"))
        (should (equal (plist-get (get-text-property 0 'agent-workspace-issue row) :lead) "Agent workspace: ")))
      (should (equal (mapcar (lambda (issue) (plist-get issue :title)) (plist-get data :issues))
                     (mapcar (lambda (alist) (alist-get 'title alist))
                             (append (plist-get agent-workspace-test-app--leads :all)
                                     (plist-get agent-workspace-test-app--leads :done))))))))

(defconst agent-workspace-test-app--prefixed
  (list :all (agent-workspace-test-app--bd-json
              '(:id "doom-pbk" :title "Agent workspace: enhancements" :status "open" :issue_type "epic")
              '(:id "doom-pbk.196" :title "Agent workspace: on it" :status "in_progress" :assignee "ada"
                :issue_type "task" :parent "doom-pbk" :labels ["build"])
              '(:id "doom-pbk.199" :title "Agent workspace: next" :status "open" :priority 2 :issue_type "bug"
                :parent "doom-pbk" :labels ["build"])
              '(:id "other-x1" :title "Imported" :status "open" :priority 2 :issue_type "task" :labels ["build"])
              '(:id "doom-qkl4" :title "Waits" :status "open" :issue_type "task"
                :dependencies [((type . "blocks") (depends_on_id . "doom-pbk.199"))
                               ((type . "blocks") (depends_on_id . "other-x1"))]))
        :ready (agent-workspace-test-app--bd-json '(:id "doom-pbk.199") '(:id "other-x1") '(:id "doom-pbk"))
        :done (agent-workspace-test-app--bd-json
               '(:id "doom-raf2.1" :title "Set up" :status "closed" :issue_type "task" :assignee "ada"
                 :closed_at "2026-01-01T10:00:00Z")))
  "What bd answers in a project whose issue prefix is doom: other-x1 an id
of another prefix (imported), doom-qkl4 blocked by both.")

(defun agent-workspace-test-app--prefixed (project &optional prefix)
  "`agent-workspace-test-app--prefixed' as PROJECT's list's data, its
prefix PREFIX (default \"doom-\")."
  (append (agent-workspace--issues-parse project agent-workspace-test-app--prefixed)
          (list :prefix (or prefix "doom-"))))

(ert-deftest agent-workspace-app/the-issues-short-ids ()
  "The issue list's ids without the project's issue prefix (\"doom-\"), in
every section, an epic's heading and what blocks an issue; the full id on
hover, and kept by the row's issue. An id of another prefix, in full. The
option off, or no prefix known (bd hasn't said, it has none): every id in
full. A long title's second row starts under its title, as before."
  (agent-workspace-test-app "short-ids"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (let* ((lines (agent-workspace--issues-lines project (agent-workspace-test-app--prefixed project) 49))
           (text (agent-workspace-test-app--text lines))
           (done (mapcar (lambda (line) (replace-regexp-in-string " [0-9]+h\\'" "" line)) text)))
      (should (member " ▌A t pbk.196 on it" text))
      (should (equal (seq-take (member " ▾ READY (2)" text) 6)
                     '(" ▾ READY (2)"
                       "  ⚙ builders  2"
                       "    e pbk Agent workspace: enhancements 1"
                       "      b pbk.199 next"
                       "    no epic 1"
                       "      t other-x1 Imported")))
      (should (member "    t qkl4 Waits pbk.199 other-x1" text))
      (should (member " ▌A t raf2.1 Set up ada" done))
      (should-not (seq-some (lambda (line) (string-search "doom-" line)) text))
      ;; The full id on hover, and what a click does; the row's issue, its
      ;; epic, theirs.
      (let ((row (seq-find (lambda (line) (string-search "pbk.199 next" line)) lines))
            (heading (seq-find (lambda (line) (string-search "pbk Agent" line)) lines))
            (blocked (seq-find (lambda (line) (string-search "qkl4 Waits" line)) lines)))
        (should (equal (get-text-property (string-search "pbk.199" row) 'help-echo row)
                       "doom-pbk.199: mouse-1 reads it"))
        (should (equal (plist-get (get-text-property 0 'agent-workspace-issue row) :id) "doom-pbk.199"))
        (should (equal (get-text-property (string-search "pbk " heading) 'help-echo heading)
                       "doom-pbk: mouse-1 reads it"))
        (should (equal (plist-get (get-text-property 0 'agent-workspace-epic heading) :id) "doom-pbk"))
        (should (equal (get-text-property (string-search "pbk.199" blocked) 'help-echo blocked)
                       "doom-pbk.199: mouse-1 reads it"))
        (should (equal (get-text-property (string-search "other-x1" blocked) 'help-echo blocked)
                       "other-x1: mouse-1 reads it")))
      ;; In full: the option off, no prefix, none set.
      (dolist (full (list (let ((agent-workspace-issues-short-ids nil))
                            (agent-workspace--issues-lines project (agent-workspace-test-app--prefixed project) 49))
                          (agent-workspace--issues-lines project (agent-workspace--issues-parse
                                                                  project agent-workspace-test-app--prefixed)
                                                         49)
                          (agent-workspace--issues-lines project (agent-workspace-test-app--prefixed project "") 49)))
        (let ((text (agent-workspace-test-app--text full)))
          (should (member " ▌A t doom-pbk.196 on it" text))
          (should (member "    e doom-pbk Agent workspace: enhancements 1" text))
          (should (member "    t doom-qkl4 Waits doom-pbk.199 other-x1" text)))))
    ;; A second row under its title, the id shorter.
    (let* ((issues (list :all (agent-workspace-test-app--bd-json
                               '(:id "doom-a1b" :title "A title long enough to need a second row here, wrapped"
                                 :status "open" :priority 2 :issue_type "task"))
                         :ready (agent-workspace-test-app--bd-json '(:id "doom-a1b"))
                         :done nil))
           (lines (agent-workspace--issues-lines project (append (agent-workspace--issues-parse project issues)
                                                                 (list :prefix "doom-"))
                                                 49))
           (first (seq-find (lambda (line) (string-search "a1b A title" line)) lines))
           (second (cadr (member first lines))))
      (should (= (- (length second) (length (string-trim-left second)))
                 (string-search "A title" first))))))

(ert-deftest agent-workspace-app/a-short-id-s-row-acts-on-its-full-id ()
  "What the list does with an issue drawn with its short id uses its full
id: RET opens it (an epic's heading, the epic); drawn again, the cursor
stays on it; c makes an agent for it, t gives it."
  (agent-workspace-test-app "short-acts"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (let ((opened nil) (given nil) (made nil))
      (with-current-buffer "*issues · short-acts*"
        (setq agent-workspace--issues-data (agent-workspace-test-app--prefixed project))
        (agent-workspace--issues-redraw project)
        (should (agent-workspace--issues-goto-id "doom-pbk.199"))
        (should (looking-at-p " +[^ ] pbk\\.199 next"))
        (cl-letf (((symbol-function 'agent-workspace--reader-show) (lambda (_project id &rest _) (push id opened))))
          (agent-workspace-issue-open)
          (forward-line -1)
          (should (get-text-property (point) 'agent-workspace-epic))
          (agent-workspace-issue-open))
        (should (equal opened '("doom-pbk" "doom-pbk.199")))
        (forward-line 1)
        (agent-workspace--issues-redraw project)
        (should (equal (plist-get (get-text-property (point) 'agent-workspace-issue) :id) "doom-pbk.199"))
        (cl-letf (((symbol-function 'agent-workspace-new) (lambda (&rest args) (push args made) nil)))
          (agent-workspace-new-here))
        (should (equal (seq-drop (car made) 2) '("doom-pbk.199" "Agent workspace: next" "bug")))
        (cl-letf (((symbol-function 'agent-workspace-give-issue)
                   (lambda (agent id &rest _) (push (list (agent-workspace-agent-name agent) id) given) 'sent))
                  ((symbol-function 'completing-read) (lambda (prompt names &rest _) (push prompt given) (car names))))
          (agent-workspace-issue-give))
        (should (equal given '(("ada" "doom-pbk.199") "Give doom-pbk.199 to: ")))
        (should (equal (plist-get (seq-find (lambda (ready) (equal (plist-get ready :id) "doom-pbk.199"))
                                            (plist-get agent-workspace--issues-data :ready))
                                  :given)
                       "ada"))))))

(ert-deftest agent-workspace-app/an-issue-s-id-is-its-link ()
  "In the issue list, an id is the only part of an issue's rows a click
reads: highlighted under the mouse, its hover its full id and what a
click does; a click on it reads its issue, an issue in progress's too,
its agent not selected.  An epic's heading's id reads the epic, a
blocker's that issue.  A section's ▾ or ▸ a link too, folding or opening
it.  A click on a title, an avatar, a type, a state or the blank space of
a row only moves the cursor there.  RET, l and o read the issue from
anywhere on its rows; RET on a blocker's id, that one."
  (agent-workspace-test-app "id-links"
    (pcase-let* ((`(,_ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder")))
                 (app (agent-workspace-open t))
                 (list (agent-workspace-test-app--list project))
                 (read nil))
      (should-not (lookup-key agent-workspace-issues-mode-map [mouse-1]))
      (with-current-buffer "*issues · id-links*"
        (setq agent-workspace--issues-data (agent-workspace-test-app--prefixed project))
        (agent-workspace--issues-redraw project)
        (select-window list)
        (cl-letf (((symbol-function 'agent-workspace--reader-show)
                   (lambda (_project id &rest _)
                     (push (list id (agent-workspace-agent-name (agent-workspace--app-selected app))) read))))
          (cl-flet* ((at (text &optional from)
                       ;; Where TEXT starts, after FROM's.
                       (save-excursion
                         (goto-char (point-min))
                         (when from (search-forward from))
                         (search-forward text)
                         (match-beginning 0)))
                     (link (pos)
                       (and (eq (get-text-property pos 'mouse-face) 'highlight)
                            (eq (key-binding [mouse-1] nil nil pos) #'agent-workspace-issue-click)
                            (list (get-text-property pos 'agent-workspace-issues-link)
                                  (get-text-property pos 'help-echo))))
                     ;; A click at POS: what Emacs runs for it there, then
                     ;; the hook after a command, in the buffer it left.
                     (click (pos)
                       (let ((last-command-event (agent-workspace-test-app--click list pos)))
                         (funcall (key-binding [mouse-1] nil nil pos) last-command-event)
                         (run-hooks 'post-command-hook))))
            ;; An issue's id: each of its characters, nothing else of its rows.
            (let ((id (at "pbk.196")))
              (dotimes (i (length "pbk.196"))
                (should (equal (link (+ id i)) '((issue . "doom-pbk.196") "doom-pbk.196: mouse-1 reads it")))))
            (dolist (else (list (at "▌A") (at "t pbk.196") (at "on it") (+ (at "on it") (length "on it"))
                                (1- (at "pbk.196")) (+ (at "pbk.196") (length "pbk.196"))))
              (should-not (link else))
              (should-not (get-text-property else 'mouse-face)))
            ;; An epic's heading's id, a blocker's, the blocked one's own; the
            ;; space between two blockers none.
            (should (equal (link (at "pbk Agent")) '((issue . "doom-pbk") "doom-pbk: mouse-1 reads it")))
            (should-not (link (at "Agent workspace: enhancements")))
            (should (equal (link (at "qkl4")) '((issue . "doom-qkl4") "doom-qkl4: mouse-1 reads it")))
            (should (equal (link (at "pbk.199" "Waits")) '((issue . "doom-pbk.199") "doom-pbk.199: mouse-1 reads it")))
            (should (equal (link (at "other-x1" "Waits")) '((issue . "other-x1") "other-x1: mouse-1 reads it")))
            (should-not (link (1- (at "other-x1" "Waits"))))
            ;; A section's ▾ or ▸, not its name.
            (should (equal (link (at "▾ READY")) '((section . ready) "READY: mouse-1 folds it")))
            (should-not (link (at "READY")))
            (should (equal (link (at "▸ DONE TODAY")) '((section . done) "DONE TODAY: mouse-1 opens it")))
            ;; A click on the title: the cursor there, nothing read.
            (click (at "next"))
            (should (= (point) (at "next")))
            (should (= (window-point list) (point)))
            (should-not read)
            ;; The click's own command there (bound over the whole list, as
            ;; a copy of the list's bindings made before had it): the same.
            (goto-char (point-min))
            (agent-workspace-issue-click (agent-workspace-test-app--click list (at "next")))
            (should (= (point) (at "next")))
            (should-not read)
            ;; On an issue in progress's title, another agent selected: that
            ;; one still; nothing read.
            (agent-workspace-select ken)
            (click (at "on it"))
            (should (eq (agent-workspace--app-selected app) ken))
            (should (equal (plist-get (get-text-property (point) 'agent-workspace-issue) :id) "doom-pbk.196"))
            ;; Its blank space, its type, its avatar: the cursor there.
            (dolist (pos (list (+ (at "on it") (length "on it")) (at "t pbk.196") (at "▌A")))
              (click pos)
              (should (= (point) pos))
              (should (eq (agent-workspace--app-selected app) ken)))
            (should-not read)
            ;; On its id: it read, ken still selected.
            (click (+ 2 (at "pbk.196")))
            (should (equal read '(("doom-pbk.196" "ken"))))
            (should (eq (agent-workspace--app-selected app) ken))
            ;; The epic's id, the epic; a blocker's, that one.
            (click (at "pbk Agent"))
            (click (1+ (at "other-x1" "Waits")))
            (click (at "pbk.199" "Waits"))
            (should (equal (mapcar #'car read) '("doom-pbk.199" "other-x1" "doom-pbk" "doom-pbk.196")))
            ;; ▸ DONE TODAY: opened; its ▾ again, folded.
            (click (at "▸ DONE TODAY"))
            (should (equal (agent-workspace-test-app--heading 'done) "▾ DONE TODAY (1)"))
            (should (string-search "raf2.1 Set up" (buffer-string)))
            (should (equal (link (at "▾ DONE TODAY")) '((section . done) "DONE TODAY: mouse-1 folds it")))
            (click (at "▾ DONE TODAY"))
            (should (equal (agent-workspace-test-app--heading 'done) "▸ DONE TODAY (1)"))
            ;; RET, l and o from the title; RET on a blocker's id, that one.
            (setq read nil)
            (dolist (key '("RET" "<return>" "l" "o"))
              (goto-char (at "next"))
              (call-interactively (key-binding (kbd key))))
            (should (equal (mapcar #'car read) (make-list 4 "doom-pbk.199")))
            (setq read nil)
            (dolist (key '("RET" "<return>"))
              (goto-char (at "other-x1" "Waits"))
              (should (eq (key-binding (kbd key)) #'agent-workspace-issue-follow))
              (call-interactively (key-binding (kbd key))))
            (goto-char (at "other-x1" "Waits"))
            (call-interactively (key-binding (kbd "l")))
            (should (equal (mapcar #'car read) '("doom-qkl4" "other-x1" "other-x1")))))))))

(ert-deftest agent-workspace-app/a-click-on-a-blocker-s-id-reads-it ()
  "A click on the id of what blocks an issue, the reader below the list
shown: the reader shows it, the cursor in it, and stays on it once the
command is done (the list's hook after a command not run, nor taking it
back to the blocked issue its cursor is on)."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-app "blocker-click"
      (agent-workspace-test-app--crew '("ada" "builder"))
      (let ((issues '((:id "c-1" :title "Build the lexer" :status "open" :priority 1 :issue_type "feature")
                      (:id "c-2" :title "Release" :status "open" :priority 2 :issue_type "task"
                       :dependencies [((type . "blocks") (depends_on_id . "c-1"))]))))
        (agent-workspace-test-app--stand-in-issues issues)
        (agent-workspace-open t)
        (let ((list (agent-workspace-test-app--list project))
              (buffer (agent-workspace--reader-buffer project)))
          (with-current-buffer "*issues · blocker-click*"
            (setq agent-workspace--issues-data
                  (agent-workspace--issues-parse project
                                                 (list :all (apply #'agent-workspace-test-app--bd-json issues)
                                                       :ready (agent-workspace-test-app--bd-json '(:id "c-1"))
                                                       :done nil)))
            (agent-workspace--issues-redraw project)
            (select-window list))
          (cl-flet ((click (text from)
                      ;; As Emacs runs a click: in the list, then the hook
                      ;; after a command in the buffer it left current.
                      (set-buffer "*issues · blocker-click*")
                      (let ((pos (save-excursion
                                   (goto-char (point-min))
                                   (search-forward from)
                                   (search-forward text)
                                   (match-beginning 0))))
                        (funcall (key-binding [mouse-1] nil nil pos)
                                 (agent-workspace-test-app--click (agent-workspace-test-app--list project) pos))
                        (run-hooks 'post-command-hook)))
                    (shown ()
                      (and (get-buffer-window buffer) (buffer-local-value 'agent-workspace--reader-id buffer))))
            ;; Its own id: c-2 read below the list.
            (click "c-2" "BLOCKED")
            (should (equal (shown) "c-2"))
            ;; Back in the list, its blocker's id: c-1, and still once done.
            (select-window (agent-workspace-test-app--list project))
            (click "c-1" "Release")
            (should (eq (window-buffer (selected-window)) buffer))
            (should (equal (shown) "c-1"))
            (should (agent-workspace-test-wait-for
                     (lambda () (not (or (buffer-local-value 'agent-workspace--reader-fetch buffer)
                                         (buffer-local-value 'agent-workspace--reader-soon buffer))))))
            (should (equal (shown) "c-1"))))))))

(ert-deftest agent-workspace-app/moving-onto-an-issue-in-progress-selects-nobody ()
  "The cursor moved onto an issue in progress, by j, k, an arrow, a search
or a click (on its avatar, its title, its id; the button's press a
command before it), leaves the agent selected and the stage as they
were; its issue highlighted, the reader, shown, on it.  Its agent isn't
selected after it either: not by a key that leaves the cursor there, a
refresh, or q in the reader.  A command there still acts on its agent.
An agent selected elsewhere: the cursor on its issue."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-app "moves-stay"
      (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder")))
                  (app (agent-workspace-open t))
                  (issues '((:id "c-1" :title "Lexer" :status "in_progress" :assignee "ada" :priority 1
                             :issue_type "task")
                            (:id "c-2" :title "Parser" :status "in_progress" :assignee "ken" :priority 2
                             :issue_type "task")
                            (:id "c-3" :title "Printer" :status "open" :priority 3 :issue_type "task"))))
        (agent-workspace-test-app--stand-in-issues issues)
        (with-current-buffer "*issues · moves-stay*"
          (setq agent-workspace--issues-data
                (agent-workspace--issues-parse project
                                               (list :all (apply #'agent-workspace-test-app--bd-json issues)
                                                     :ready (agent-workspace-test-app--bd-json '(:id "c-3"))
                                                     :done nil)))
          (agent-workspace--issues-redraw project))
        (cl-labels ((to-list ()
                      (select-window (agent-workspace-test-app--list project))
                      (set-buffer (window-buffer (selected-window))))
                    (at (text)
                      (save-excursion
                        (goto-char (point-min))
                        (search-forward text)
                        (match-beginning 0)))
                    (click (text)
                      ;; As Emacs runs one: the press puts the cursor there,
                      ;; then the click, the hook after each.
                      (to-list)
                      (let* ((window (selected-window))
                             (pos (at text))
                             (last-command-event (list 'down-mouse-1 (list window pos '(0 . 0) 0))))
                        (goto-char pos)
                        (run-hooks 'post-command-hook)
                        (setq last-command-event (agent-workspace-test-app--click window pos))
                        (funcall (key-binding [mouse-1] nil nil pos) last-command-event)
                        (run-hooks 'post-command-hook)))
                    (key (key)
                      ;; KEY pressed where the cursor is, the hook after it
                      ;; in the buffer it left selected.
                      (let ((last-command-event (aref (kbd key) 0)))
                        (call-interactively (key-binding (kbd key)))
                        (set-buffer (window-buffer (selected-window)))
                        (run-hooks 'post-command-hook)))
                    (find (search text)
                      ;; TEXT searched for, the hook after it.
                      (funcall search text)
                      (run-hooks 'post-command-hook))
                    (here ()
                      (plist-get (get-text-property (point) 'agent-workspace-issue) :id))
                    (highlighted ()
                      (plist-get (get-text-property (overlay-start agent-workspace--issues-hl)
                                                    'agent-workspace-issue)
                                 :id))
                    (stage ()
                      (list (agent-workspace--app-selected app) (agent-workspace--app-view app)
                            (and (get-buffer-window (agent-workspace-agent-buffer ken)) t)
                            (and (get-buffer-window (agent-workspace-agent-buffer ada)) t))))
          (agent-workspace-select ken)
          (let ((stage (stage))
                (reader (agent-workspace--reader-buffer project)))
            (should (equal stage (list ken 'stage t nil)))
            ;; Its avatar, its title: the cursor and the highlight there.
            (dolist (text '("▌A" "Lexer"))
              (agent-workspace--issues-goto-agent ken)
              (click text)
              (should (equal (list (here) (highlighted)) '("c-1" "c-1")))
              (should (equal (stage) stage)))
            ;; A command there acts on its agent; a key that leaves the
            ;; cursor there, the list drawn again: ken still selected.
            (should (eq (agent-workspace--current) ada))
            (let ((last-command-event ?g))
              (run-hooks 'post-command-hook)
              (agent-workspace--issues-redraw project)
              (run-hooks 'post-command-hook))
            (should (equal (here) "c-1"))
            (should (equal (stage) stage))
            ;; By a key or a search, from ken's onto ada's and back.
            (pcase-dolist (`(,onto ,back)
                           (list (list (lambda () (key "k")) (lambda () (key "j")))
                                 (list (lambda () (key "<up>")) (lambda () (key "<down>")))
                                 (list (lambda () (find #'search-backward "Lexer"))
                                       (lambda () (find #'search-forward "Parser")))))
              (agent-workspace--issues-goto-agent ken)
              (to-list)
              (funcall onto)
              (should (equal (list (here) (highlighted)) '("c-1" "c-1")))
              (should (eq (agent-workspace--current) ada))
              (should (equal (stage) stage))
              (funcall back)
              (should (equal (list (here) (highlighted)) '("c-2" "c-2")))
              (should (equal (stage) stage)))
            ;; An agent selected elsewhere: the cursor on its issue.
            (dolist (agent (list ada ken))
              (agent-workspace-select agent)
              (to-list)
              (should (eq (agent-workspace--app-selected app) agent))
              (should (eq (agent-workspace--issues-agent-at) agent))
              (should (equal (highlighted) (here))))
            (should (equal (stage) stage))
            ;; Its id: it read, the cursor in it; q: back on it in the list.
            (click "c-1")
            (should (eq (window-buffer (selected-window)) reader))
            (should (equal (buffer-local-value 'agent-workspace--reader-id reader) "c-1"))
            (should (equal (stage) stage))
            (key "q")
            (should-not (get-buffer-window reader))
            (should (equal (buffer-name (window-buffer (selected-window))) "*issues · moves-stay*"))
            (should (equal (here) "c-1"))
            (should (equal (stage) stage))
            ;; The reader shown, another's title clicked: that one shown,
            ;; the cursor in the list.
            (click "c-3")
            (click "Lexer")
            (should (equal (buffer-local-value 'agent-workspace--reader-id reader) "c-1"))
            (should (eq (selected-window) (agent-workspace-test-app--list project)))
            (should (equal (stage) stage))
            ;; j and k: the reader on each.
            (pcase-dolist (`(,key ,id) '(("j" "c-2") ("k" "c-1")))
              (key key)
              (should (equal (buffer-local-value 'agent-workspace--reader-id reader) id))
              (should (eq (selected-window) (agent-workspace-test-app--list project)))
              (should (equal (stage) stage)))))))))

(ert-deftest agent-workspace-app/the-issues-deferred ()
  "Deferred issues (bd's status) in a section of their own, by priority,
between BLOCKED and DONE TODAY, folded as the app opens; an epic left
out; one opened, under READY; with none, no section."
  (agent-workspace-test-app "deferred"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (with-current-buffer "*issues · deferred*"
      (cl-flet* ((show (first ready)
                   ;; bd's answers, d-1's status FIRST, READY what bd ready lists.
                   (setq agent-workspace--issues-data
                         (agent-workspace--issues-parse
                          project
                          `(:all (((id . "d-1") (title . "Later") (status . ,first) (priority . 3))
                                  ((id . "d-2") (title . "Sooner") (status . "deferred") (priority . 1)
                                   (defer_until . "2099-01-01T00:00:00Z"))
                                  ((id . "d-3") (title . "Some epic") (status . "deferred") (issue_type . "epic"))
                                  ((id . "d-4") (title . "Stuck") (status . "blocked")))
                            :ready ,ready :done nil)))
                   (agent-workspace--issues-redraw project))
                 (ids (section)
                   (mapcar (lambda (issue) (plist-get issue :id)) (plist-get agent-workspace--issues-data section)))
                 (text () (buffer-substring-no-properties (point-min) (point-max))))
        (show "deferred" nil)
        (should (equal (ids :deferred) '("d-2" "d-1")))
        (should-not (ids :ready))
        (should (equal (ids :blocked) '("d-4")))
        (should (equal (agent-workspace-test-app--heading 'deferred) "▸ DEFERRED (2)"))
        (should-not (string-search "Later" (text)))
        (should (string-match-p "BLOCKED (1)\\(?:.\\|\n\\)*DEFERRED (2)\\(?:.\\|\n\\)*DONE TODAY (0)" (text)))
        ;; TAB opens it.
        (agent-workspace--issues-goto-section 'deferred)
        (agent-workspace-issue-fold)
        (should (equal (agent-workspace-test-app--heading 'deferred) "▾ DEFERRED (2)"))
        (should (string-match-p "d-2 Sooner +P1\\(?:.\\|\n\\)*d-1 Later" (text)))
        (should-not (string-search "Some epic" (text)))
        ;; Opened: under READY.
        (show "open" '(((id . "d-1"))))
        (should (equal (ids :ready) '("d-1")))
        (should (equal (ids :deferred) '("d-2")))
        (should (equal (agent-workspace-test-app--heading 'deferred) "▾ DEFERRED (1)"))
        ;; None: no section.
        (setq agent-workspace--issues-data (agent-workspace--issues-parse project agent-workspace-test-app--bd))
        (agent-workspace--issues-redraw project)
        (should-not (agent-workspace-test-app--heading 'deferred))
        (should-not (string-search "DEFERRED" (text)))))))

(defconst agent-workspace-test-app--refresh (symbol-function 'agent-workspace--issues-refresh)
  "issues.el's fetch, as it is (the tests' app stubs it).")

(ert-deftest agent-workspace-app/the-issue-prefix-asked-of-bd-once ()
  "The project's issue prefix asked of bd (its config's issue_prefix) with
the list's first fetch, beside the issues, and kept: the next fetches ask
for the issues alone. gr asks again (bd rename-prefix). bd failing to
say: the list drawn in full, asked again with the next fetch. None set:
in full, not asked again."
  (should (equal (agent-workspace--issues-prefix-of '((key . "issue_prefix") (schema_version . 1) (value . "doom")))
                 "doom-"))
  (should (equal (agent-workspace--issues-prefix-of '((value . "doom-"))) "doom-"))
  (should (equal (agent-workspace--issues-prefix-of '((key . "issue_prefix") (value . ""))) ""))
  (should (equal (agent-workspace--issues-prefix-of '(((id . "p-1")))) ""))
  (should-not (agent-workspace--issues-prefix-of 'error))
  (agent-workspace-test-app "prefix"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (make-directory (expand-file-name ".beads" project))
    (agent-workspace-open t)
    (let* ((calls nil)
           (prefix "doom")
           (buffer (agent-workspace--issues-buffer project))
           ;; bd answering the fetch running: ASKED, whether it asked for
           ;; the prefix.
           (answer (lambda ()
                     (let ((asked nil))
                       (dolist (call (prog1 (nreverse calls) (setq calls nil)))
                         (funcall (cdr call)
                                  (cond ((member "config" (car call))
                                         (setq asked t)
                                         (if (eq prefix 'error) 'error `((key . "issue_prefix") (value . ,prefix))))
                                        ((member "ready" (car call)) (plist-get agent-workspace-test-app--prefixed :ready))
                                        ((member "closed" (car call)) nil)
                                        (t (plist-get agent-workspace-test-app--prefixed :all)))))
                       asked)))
           (shown (lambda () (with-current-buffer buffer (buffer-substring-no-properties (point-min) (point-max))))))
      (cl-letf (((symbol-function 'agent-workspace--issues-refresh) agent-workspace-test-app--refresh)
                ((symbol-function 'agent-workspace--bd)
                 (lambda (_dir args callback) (push (cons args callback) calls) nil)))
        (agent-workspace--issues-refresh project)
        (should (= (length calls) 4))
        (should (member '("config" "get" "issue_prefix" "--json") (mapcar #'car calls)))
        (should (funcall answer))
        (should (equal (plist-get (buffer-local-value 'agent-workspace--issues-data buffer) :prefix) "doom-"))
        (should (string-search "pbk.199 next" (funcall shown)))
        (should-not (string-search "doom-pbk.199" (funcall shown)))
        ;; Kept: not asked again.
        (agent-workspace--issues-refresh project)
        (should (= (length calls) 3))
        (should-not (funcall answer))
        (should (string-search "pbk.199 next" (funcall shown)))
        ;; gr: asked again, renamed since.
        (setq prefix "dm")
        (with-current-buffer buffer (agent-workspace-issues-refresh))
        (should (= (length calls) 4))
        (should (funcall answer))
        (should (string-search "doom-pbk.199 next" (funcall shown)))
        ;; bd failing to say: in full, asked again next time.
        (setq prefix 'error)
        (with-current-buffer buffer (agent-workspace-issues-refresh))
        (should (funcall answer))
        (should-not (plist-get (buffer-local-value 'agent-workspace--issues-data buffer) :error))
        (should (string-search "doom-pbk.199 next" (funcall shown)))
        (setq prefix "doom")
        (agent-workspace--issues-refresh project)
        (should (funcall answer))
        (should (string-search "pbk.199 next" (funcall shown)))
        (should-not (string-search "doom-pbk.199" (funcall shown)))
        ;; None set: in full, and kept so.
        (setq prefix "")
        (with-current-buffer buffer (agent-workspace-issues-refresh))
        (should (funcall answer))
        (should (string-search "doom-pbk.199 next" (funcall shown)))
        (agent-workspace--issues-refresh project)
        (should-not (funcall answer))))))

(ert-deftest agent-workspace-app/the-issues-folds-kept ()
  "What's folded kept through each fetch and redraw while the app is open;
the app opened again, `agent-workspace-issues-folded' folded, the others
open: DONE TODAY by default, the option's own otherwise (doom-pbk.204)."
  (agent-workspace-test-app "folds-kept"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (make-directory (expand-file-name ".beads" project))
    (let ((calls nil))
      (cl-letf (((symbol-function 'agent-workspace--issues-refresh) agent-workspace-test-app--refresh)
                ((symbol-function 'agent-workspace--bd)
                 (lambda (_dir args callback) (push (cons args callback) calls) nil)))
        (cl-flet* ((answer ()
                     ;; bd answering the fetch running.
                     (should calls)
                     (dolist (call (prog1 (nreverse calls) (setq calls nil)))
                       (funcall (cdr call)
                                (cond ((member "config" (car call)) '((key . "issue_prefix") (value . "")))
                                      ((member "ready" (car call)) (plist-get agent-workspace-test-app--bd :ready))
                                      ((member "closed" (car call)) (plist-get agent-workspace-test-app--bd :done))
                                      (t (plist-get agent-workspace-test-app--bd :all))))))
                   ;; The app opened, its first fetch answered.
                   (open () (agent-workspace-open t) (answer))
                   (fetch () (agent-workspace--issues-refresh project) (answer))
                   (headings ()
                    (with-current-buffer (agent-workspace--issues-buffer project)
                      (mapcar #'agent-workspace-test-app--heading '(doing ready blocked done)))))
          (open)
          (should (equal (headings) '("▾ IN PROGRESS (1)" "▾ READY (3)" "▾ BLOCKED (1)" "▸ DONE TODAY (1)")))
          (with-current-buffer (agent-workspace--issues-buffer project)
            (agent-workspace--issues-goto-section 'done)
            (agent-workspace-issue-fold)
            (agent-workspace--issues-goto-section 'ready)
            (agent-workspace-issue-fold))
          (should (equal (headings) '("▾ IN PROGRESS (1)" "▸ READY (3)" "▾ BLOCKED (1)" "▾ DONE TODAY (1)")))
          ;; Fetched again, twice, and drawn again: as they were.
          (fetch)
          (fetch)
          (agent-workspace--issues-redraw project)
          (should (equal (headings) '("▾ IN PROGRESS (1)" "▸ READY (3)" "▾ BLOCKED (1)" "▾ DONE TODAY (1)")))
          (with-current-buffer (agent-workspace--issues-buffer project)
            (should (string-search "p-0 Set up" (buffer-string)))
            (should-not (string-search "Why does it crash" (buffer-string))))
          ;; Opened again: DONE TODAY folded, the rest open.
          (agent-workspace--close-app project)
          (open)
          (should (equal (headings) '("▾ IN PROGRESS (1)" "▾ READY (3)" "▾ BLOCKED (1)" "▸ DONE TODAY (1)")))
          ;; The option's: READY and BLOCKED folded as it opens, DONE TODAY open.
          (agent-workspace--close-app project)
          (let ((agent-workspace-issues-folded '(ready blocked)))
            (open)
            (should (equal (headings) '("▾ IN PROGRESS (1)" "▸ READY (3)" "▸ BLOCKED (1)" "▾ DONE TODAY (1)")))))))))

(ert-deftest agent-workspace-app/the-issues-drawn-again-only-changed ()
  "A fetch whose issues the list draws as they were (bd wrote what it
doesn't show: a note, a claim's lease): not drawn again, its header alone
made again (its ⟳ gone), what follows a fetch done all the same; one that
changed them, drawn (doom-ijuj.8: each of bd's writes drew the whole list
again)."
  (agent-workspace-test-app "drawn-only-changed"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (make-directory (expand-file-name ".beads" project))
    (let* ((calls nil)
           (draws 0)
           (headers 0)
           (fetched 0)
           (all (plist-get agent-workspace-test-app--bd :all))
           (lines (symbol-function 'agent-workspace--issues-lines))
           (force (symbol-function 'force-mode-line-update))
           (agent-workspace-issues-fetched-functions (list (lambda (&rest _) (cl-incf fetched)))))
      (cl-letf (((symbol-function 'agent-workspace--issues-refresh) agent-workspace-test-app--refresh)
                ((symbol-function 'agent-workspace--bd)
                 (lambda (_dir args callback) (push (cons args callback) calls) nil))
                ((symbol-function 'agent-workspace--issues-lines)
                 (lambda (&rest args) (cl-incf draws) (apply lines args)))
                ((symbol-function 'force-mode-line-update)
                 (lambda (&optional every)
                   (when (and (not every) (derived-mode-p 'agent-workspace-issues-mode))
                     (cl-incf headers))
                   (funcall force every))))
        (cl-flet* ((answer ()
                     ;; bd answering the fetch running, its issues ALL.
                     (should calls)
                     (dolist (call (prog1 (nreverse calls) (setq calls nil)))
                       (funcall (cdr call)
                                (cond ((member "config" (car call)) '((key . "issue_prefix") (value . "")))
                                      ((member "ready" (car call)) (plist-get agent-workspace-test-app--bd :ready))
                                      ((member "closed" (car call)) (plist-get agent-workspace-test-app--bd :done))
                                      (t all)))))
                   (fetch () (agent-workspace--issues-refresh project) (answer))
                   (shown ()
                     (with-current-buffer (agent-workspace--issues-buffer project)
                       (buffer-substring-no-properties (point-min) (point-max)))))
          (agent-workspace-open t)
          (answer)
          (should (string-search "Fix the parser" (shown)))
          (setq draws 0 fetched 0 headers 0)
          ;; As they were: not drawn, its header made again.
          (fetch)
          (should (= draws 0))
          (should (= headers 1))
          (should (= fetched 1))
          ;; A note and a lease written: nothing the list draws.
          (setq all (cons (append (car all) '((notes . "a note") (lease_expires_at . "2026-12-15T01:00:00Z")))
                          (cdr all)))
          (fetch)
          (should (= draws 0))
          (should (= fetched 2))
          ;; A title changed: drawn.
          (setq all (cons (cons '(title . "Fix the parser, again") (car all)) (cdr all)))
          (fetch)
          (should (= draws 1))
          (should (= fetched 3))
          (should (string-search "Fix the parser, again" (shown))))))))

(ert-deftest agent-workspace-app/the-issues-refresh-said ()
  "gr's fetch, ended, said in the echo area with the sections' counts,
nothing changed too, once; bd failing or not answering, that; a fetch by
itself, one asked for while gr's runs too, says nothing."
  (agent-workspace-test-app "refresh-said"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (make-directory (expand-file-name ".beads" project))
    (let ((calls nil)
          (said nil)
          (all (append (plist-get agent-workspace-test-app--bd :all)
                       '(((id . "p-7") (title . "Later") (status . "deferred")))))
          (counts "Issues refreshed: 1 in progress, 3 ready, 1 blocked, 1 deferred"))
      (cl-letf (((symbol-function 'agent-workspace--issues-refresh) agent-workspace-test-app--refresh)
                ((symbol-function 'agent-workspace--bd)
                 (lambda (_dir args callback) (push (cons args callback) calls) nil))
                ((symbol-function 'message)
                 (lambda (format &rest args)
                   (when-let* ((text (and format (apply #'format-message format args)))
                               ((string-prefix-p "Issues " text)))
                     (push text said)))))
        (cl-flet ((answer ()
                    ;; bd answering the fetch running, its issues ALL.
                    (should calls)
                    (dolist (call (prog1 (nreverse calls) (setq calls nil)))
                      (funcall (cdr call)
                               (cond ((member "config" (car call)) '((key . "issue_prefix") (value . "")))
                                     ((member "ready" (car call)) (plist-get agent-workspace-test-app--bd :ready))
                                     ((member "closed" (car call)) nil)
                                     (t all)))))
                  (gr ()
                    (with-current-buffer (agent-workspace--issues-buffer project) (agent-workspace-issues-refresh)))
                  (said () (prog1 (nreverse said) (setq said nil))))
          ;; The app's own fetch, and one by itself: nothing.
          (agent-workspace-open t)
          (answer)
          (agent-workspace--issues-refresh project)
          (answer)
          (should-not (said))
          ;; gr, nothing changed: said once it ended, not before.
          (gr)
          (should-not (said))
          ;; Another asked for meanwhile: gr's said, not it.
          (agent-workspace--issues-refresh project)
          (answer)
          (should (equal (said) (list counts)))
          (answer)
          (should-not (said))
          ;; bd failing.
          (setq all 'error)
          (gr)
          (answer)
          (should (equal (said) '("Issues not refreshed: bd didn't answer: bd list, in the project, shows why.")))
          ;; bd hanging: gr's fetch said stopped, one by itself not.
          (gr)
          (agent-workspace--issues-timed-out
           project (buffer-local-value 'agent-workspace--issues-pending (agent-workspace--issues-buffer project)))
          (should (equal (said) (list (format "Issues not refreshed: bd didn't answer in %ss: gr fetches again."
                                              agent-workspace-issues-timeout))))
          (agent-workspace--issues-refresh project)
          (agent-workspace--issues-timed-out
           project (buffer-local-value 'agent-workspace--issues-pending (agent-workspace--issues-buffer project)))
          (should-not (said)))))))

(ert-deftest agent-workspace-app/the-issues-drawn-once-shown ()
  "The issue list to be drawn while no window shows it (its crew's
workspace not the one shown): not drawn, stale; drawn once a window shows
it, not when it leaves one (doom-ijuj.8: drawn for nobody as bd's writes
came)."
  (agent-workspace-test-app "drawn-once-shown"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (let* ((buffer (agent-workspace--issues-buffer project))
           (window (get-buffer-window buffer))
           (shown (lambda () (with-current-buffer buffer
                               (buffer-substring-no-properties (point-min) (point-max))))))
      (with-current-buffer buffer
        (setq agent-workspace--issues-data (agent-workspace--issues-parse project agent-workspace-test-app--bd)))
      (agent-workspace--issues-redraw project)
      (should (string-search "Fix the parser" (funcall shown)))
      ;; Its window showing another buffer: not drawn, stale.
      (set-window-dedicated-p window nil)
      (set-window-buffer window (get-buffer-create " *elsewhere*"))
      (with-current-buffer buffer
        (setq agent-workspace--issues-data (list :error "bd failed")))
      (agent-workspace--issues-redraw project)
      (should-not (string-search "bd failed" (funcall shown)))
      (with-current-buffer buffer
        (should agent-workspace--issues-stale)
        (should (memq #'agent-workspace--issues-shown-h window-buffer-change-functions))
        ;; Redisplay runs the hook (none in batch) for the buffer a window
        ;; showed before too: not drawn for that.
        (agent-workspace--issues-shown-h window))
      (should-not (string-search "bd failed" (funcall shown)))
      ;; Shown again: drawn.
      (set-window-buffer window buffer)
      (with-current-buffer buffer
        (agent-workspace--issues-shown-h window))
      (should (string-search "bd failed" (funcall shown)))
      (should-not (buffer-local-value 'agent-workspace--issues-stale buffer))
      (kill-buffer " *elsewhere*"))))

(ert-deftest agent-workspace-app/a-redraw-every-frame-s-mode-lines-for-the-tally ()
  "The app drawn again (an agent's change): its frame's mode and header
lines made again; every frame's only when its crew's tally changed, which
other frames' mode lines say (doom-ijuj.8: every frame's at each change)."
  (agent-workspace-test-app "tally-said"
    (let* ((ada (car (agent-workspace-test-app--crew '("ada" "builder"))))
           (every 0)
           (force (symbol-function 'force-mode-line-update)))
      (agent-workspace-open t)
      (let ((app (agent-workspace--app project)))
        (cl-letf (((symbol-function 'force-mode-line-update)
                   (lambda (&optional all) (when all (cl-incf every)) (funcall force all))))
          (agent-workspace--redraw app)
          (setq every 0)
          (agent-workspace--redraw app)
          (should (= every 0))
          ;; Its hand raised: its tally changed.
          (setf (agent-workspace-agent-state ada) 'hand)
          (agent-workspace--redraw app)
          (should (= every 1))
          (agent-workspace--redraw app)
          (should (= every 1)))))))

(ert-deftest agent-workspace-app/an-epic-s-heading ()
  "On an epic's heading: j/k go from issue to issue over it, as over a
role's; RET opens the epic; t says it's an epic, nothing given; drawn
again, the cursor stays on it."
  (agent-workspace-test-app "heading"
    (agent-workspace-test-app--crew '("ada" "builder"))
    (agent-workspace-open t)
    (let ((opened nil) (sent nil))
      (with-current-buffer "*issues · heading*"
        (setq agent-workspace--issues-data (agent-workspace--issues-parse project agent-workspace-test-app--epics))
        (agent-workspace--issues-redraw project)
        (cl-flet ((at () (plist-get (get-text-property (point) 'agent-workspace-issue) :id)))
          (agent-workspace--issues-goto-id "b-2")
          (agent-workspace-issue-next)
          (should (equal (at) "b-1"))
          (agent-workspace-issue-next 3)
          (should (equal (at) "b-5"))
          (agent-workspace-issue-previous 2)
          (should (equal (at) "b-4"))
          (agent-workspace-issue-previous 2)
          (should (equal (at) "b-2"))
          ;; On e-1's heading.
          (forward-line -1)
          (agent-workspace-issue-next)
          (should (equal (at) "b-2"))
          (forward-line 1)
          (should (equal (plist-get (get-text-property (point) 'agent-workspace-epic) :id) "e-1"))
          (cl-letf (((symbol-function 'agent-workspace--reader-show)
                     (lambda (project id &rest _) (push (list id project) opened))))
            (agent-workspace-issue-open))
          (should (equal opened (list (list "e-1" (agent-workspace--root project)))))
          (cl-letf (((symbol-function 'agent-workspace-send) (lambda (&rest args) (push args sent))))
            (should (equal (cadr (should-error (agent-workspace-issue-give) :type 'user-error))
                           "e-1 is an epic: give one of its issues")))
          (should-not sent)
          (should-not (agent-workspace-agent-issue (car (agent-workspace-agents project))))
          ;; Drawn again: still on it.
          (agent-workspace--issues-redraw project)
          (should (equal (plist-get (get-text-property (point) 'agent-workspace-epic) :id) "e-1"))
          (should (equal (get-text-property (point) 'agent-workspace-role) "builder")))))))

(ert-deftest agent-workspace-app/giving-an-issue ()
  "t gives a ready issue to an agent (the selected one first): its worktree
on the issue's branch, then sent \"Work on ID: TITLE\" now, or after its
turn; noted as its. Its worktree with changes not committed: refused,
nothing sent."
  (agent-workspace-test-app "give"
    (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
      (agent-workspace-open t)
      (let ((sent nil))
        (cl-letf (((symbol-function 'agent-workspace-send)
                   (lambda (agent text &rest args) (push (list (agent-workspace-agent-name agent) text args) sent) 'sent))
                  ((symbol-function 'completing-read) (lambda (_prompt names &rest _) (car names))))
          (with-current-buffer "*issues · give*"
            (setq agent-workspace--issues-data (agent-workspace--issues-parse project agent-workspace-test-app--bd))
            (agent-workspace--issues-redraw project)
            (agent-workspace--issues-goto-id "p-2")
            (agent-workspace-issue-give)
            (should (equal sent '(("ada" "Work on p-2: Build the lexer, a title long enough to need two rows in a column fifty wide" (:submit t)))))
            (should (equal (agent-workspace-agent-issue ada) "p-2"))
            (should (equal (agent-workspace-agent-branch ada) "task/p-2-build-lexer-title-long"))
            ;; Given until fetched again: not offered to another meanwhile
            ;; (doom-pbk.181).
            (should (equal (plist-get (seq-find (lambda (ready) (equal (plist-get ready :id) "p-2"))
                                                (plist-get agent-workspace--issues-data :ready))
                                      :given)
                           "ada"))
            (should-not (agent-workspace--still-ready project "p-2"))
            ;; Changes there: refused, nothing sent, nothing given.
            (write-region "half\n" nil (expand-file-name "wip" (agent-workspace-agent-worktree ada)))
            (agent-workspace--issues-goto-id "p-3")
            (should-error (agent-workspace-issue-give) :type 'user-error)
            (should (= (length sent) 1))
            (should (equal (agent-workspace-agent-issue ada) "p-2"))
            ;; Not one in progress.
            (agent-workspace--issues-goto-id "p-1")
            (should-error (agent-workspace-issue-give) :type 'user-error)))))))

(ert-deftest agent-workspace-app/a-small-frame-leaves-the-minibuffer-room ()
  "In a frame 80x24 (a terminal's), the app laid out: its windows' least
height below the frame's, a bar's its one line, the stage's rows below the
bars theirs; the minibuffer grows (a prompt, vertico's list), the frame's
height as it was (doom-pbk.78)."
  (agent-workspace-test-app "small"
    (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder") '("sam" "investigator")
                     '("liz" "builder") '("tom" "builder"))
    (agent-workspace-test-frame-size 80 24)
    (agent-workspace-open t)
    (let ((height (frame-height)))
      (should (< (window-min-size (frame-root-window)) (window-total-height (frame-root-window))))
      (dolist (agent (agent-workspace-agents project))
        (when-let* ((bar (get-buffer-window (agent-workspace--bar-buffer agent))))
          (should (= (window-min-size bar) 1))))
      ;; Every pane folded: the rows below the bars, fewer than 4.
      (setf (agent-workspace--app-open (agent-workspace--app project)) nil)
      (agent-workspace-layout (agent-workspace--app project))
      (let ((hint (get-buffer-window (agent-workspace--hint-buffer project))))
        (should (= (window-min-size hint) 1)))
      (should (< (window-min-size (frame-root-window)) (window-total-height (frame-root-window))))
      (let ((before (window-total-height (frame-root-window))))
        (window-resize (minibuffer-window) 6)
        (should (= (window-total-height (minibuffer-window)) 7))
        (should (= (window-total-height (frame-root-window)) (- before 6)))
        (window-resize (minibuffer-window) -6))
      (should (= (frame-height) height)))))

(ert-deftest agent-workspace-app/at-80x24-a-pane-opens ()
  "In a frame 80x24 (a terminal's), three agents: the issue list 24 wide
\(the stage 56), the stage keeping an open pane of 10 rows or more, the
Activity panel's bar in view; another agent opened (TAB, a click): its
pane, as tall; the Activity panel opened there (#), its feed as tall.
Lower still, too low for it on the stage: # shows it full size
\(doom-pbk.79)."
  (agent-workspace-test-app "small-pane"
    (let ((agent-workspace--activity-pane-shown t)
          (agent-workspace--activity-pane-opened (make-hash-table :test #'eq :weakness 'key)))
      (pcase-let ((`(,ada ,ken ,_sam) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder") '("sam" "investigator"))))
        (agent-workspace-test-frame-size 80 24)
        (let ((app (agent-workspace-open t)))
          (agent-workspace-layout app)
          (should (= (window-total-width (agent-workspace-test-app--issues-window project)) 24))
          (let ((pane (get-buffer-window (agent-workspace-agent-buffer ada))))
            (should pane)
            (should (>= (window-body-height pane) 10))
            (should (get-buffer-window (agent-workspace--activity-pane-bar-buffer project))))
          ;; Another opened.
          (agent-workspace-select ken t)
          (let ((pane (get-buffer-window (agent-workspace-agent-buffer ken))))
            (should pane)
            (should (eq (selected-window) pane))
            (should (>= (window-body-height pane) 10)))
          ;; The Activity panel, on the stage.
          (with-current-buffer (agent-workspace--issues-buffer project)
            (agent-workspace-room-compose))
          (should (eq (agent-workspace--app-view app) 'stage))
          (should (>= (window-body-height (get-buffer-window (agent-workspace--room-buffer project))) 10))
          (should (eq (window-buffer) (agent-workspace--compose-buffer project)))
          ;; Lower: full size.
          (agent-workspace--activity-pane-toggle app)
          (agent-workspace-test-frame-size 80 7)
          (agent-workspace-layout app)
          (with-current-buffer (agent-workspace--issues-buffer project)
            (agent-workspace-room-compose))
          (should (eq (agent-workspace--app-view app) 'activity))
          (should (eq (window-buffer) (agent-workspace--compose-buffer project))))))))

(ert-deftest agent-workspace-app/the-stage-away-the-cursor-stays ()
  "The stage not shown (the Activity panel full size, V; the branches, b),
the cursor in the compose line or the branches: an agent's canvas showing something new
(Agent UI showing it, the canvas current), a panel, its session started
again, an agent made lay nothing out, the cursor where it was; a layout
with another buffer current (a resize's) keeps it there too. Back on the
stage, the canvas's tab is shown (doom-pbk.67)."
  (agent-workspace-test-app "away"
    (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
      (let* ((app (agent-workspace-open t))
             (layouts 0)
             (count (lambda (&rest _) (cl-incf layouts)))
             (canvas nil))
        (advice-add 'agent-workspace-layout :before count)
        (unwind-protect
            (cl-flet ((changes (n)
                        ;; Shown on its canvas with the canvas current, as Agent UI does.
                        (with-current-buffer (or canvas (current-buffer))
                          (setq canvas (agent-workspace-test-app--canvas-show ada (list :type "text" :id (format "t%d" n)
                                                                         :text "News"))))
                        (with-current-buffer canvas
                          (agent-workspace--changed ada 'panels)
                          (agent-workspace--changed ada 'session))))
              ;; The Activity panel full size, the cursor in the compose line.
              (agent-workspace-activity-pane-full)
              (let ((compose (get-buffer-window (agent-workspace--compose-buffer project))))
                (select-window compose)
                (setq layouts 0)
                (changes 1)
                (changes 2)
                (agent-workspace-create :role "builder" :name "ken")
                (should (= layouts 0))
                (should (eq (selected-window) compose))
                (should (eq (window-buffer) (agent-workspace--compose-buffer project)))
                ;; A layout with the canvas current: the cursor stays.
                (with-current-buffer canvas (agent-workspace-layout app))
                (should (eq (window-buffer) (agent-workspace--compose-buffer project))))
              ;; The branches in the stage's place, the cursor there.
              (agent-workspace-view-stage)
              (agent-workspace-branches)
              (let ((view (window-buffer)))
                (should (eq (agent-workspace--app-view app) 'branches))
                (setq layouts 0)
                (changes 3)
                (agent-workspace-create :role "builder" :name "liz")
                (should (= layouts 0))
                (should (eq (window-buffer) view))
                (with-current-buffer view (agent-workspace-branches-quit)))
              ;; The stage back: ada's pane open shows her canvas.
              (agent-workspace-select ada)
              (should (eq (agent-workspace--app-view app) 'stage))
              (should (get-buffer-window canvas)))
          (advice-remove 'agent-workspace-layout count))))))

;; ====== WORKSPACES ======

(defmacro agent-workspace-test-app--persp (&rest body)
  "BODY with persp-mode on, in its workspace \"main\"; off after.
In a window of its own: persp-mode puts a workspace's windows in the
frame's (the crew's issue list in its first, a side window), and the one
the test found, put back after it as it was when deleted (ERT's window
excursion around each test), would be a side window alone, which no test
after could split."
  (declare (indent 0))
  `(let ((persp-auto-save-opt 0)
         (persp-auto-resume-time -1)
         (agent-workspace--workspaces-left nil)
         (agent-workspace-minimap nil)
         (persp-save-dir (file-name-as-directory (agent-workspace-test-tmp-file "persp"))))
     (let ((found (selected-window)))
       (select-window (split-window))
       (delete-window found))
     (persp-mode 1)
     (persp-add-new "main")
     (persp-frame-switch "main")
     (unwind-protect (progn ,@body)
       (persp-mode -1))))

(defun agent-workspace-test-app--current-persp ()
  "The current persp-mode workspace: `persp-get-current' (persp-mode 4),
`get-current-persp' where it isn't there (persp-mode 3, Doom's)."
  (if (fboundp 'persp-get-current)
      (persp-get-current)
    (with-suppressed-warnings ((obsolete get-current-persp))
      (get-current-persp))))

(ert-deftest agent-workspace-app/its-own-workspace ()
  "SPC o w: the crew's own workspace, made; q back to the one you came from
\(the crew on, its tally there); its workspace killed however (SPC TAB d):
the crew closes, its agents exit, its buffers go."
  (agent-workspace-test-app "persp"
    (agent-workspace-test-app--persp
      (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
        (agent-workspace-open)
        (should (equal (persp-name (agent-workspace-test-app--current-persp)) "crew · persp"))
        (should (memq (agent-workspace-agent-buffer ada) (persp-buffers (agent-workspace-test-app--current-persp))))
        (agent-workspace-leave)
        (should (equal (persp-name (agent-workspace-test-app--current-persp)) "main"))
        (setf (agent-workspace-agent-state ada) 'hand)
        (should (string-match-p "!1" (agent-workspace--tally-mode-line)))
        (agent-workspace-open)
        (should (equal (persp-name (agent-workspace-test-app--current-persp)) "crew · persp"))
        ;; Killed as SPC TAB d kills it.
        (persp-kill "crew · persp")
        (should-not (agent-workspace--app project))
        (should-not (agent-workspace-agents project))
        (should (eq (agent-workspace-agent-state ada) 'home))
        (should-not (get-buffer "*issues · persp*"))
        (should-not (persp-get-by-name "crew · persp" *persp-hash* nil))))))

(ert-deftest agent-workspace-app/its-workspace-killed-from-another ()
  "The crew left (q), main split in two with a side window: its workspace
killed from main (C-u SPC TAB d) closes the crew, main's windows as they
were, its side window too (doom-pbk.159: down to one window)."
  (agent-workspace-test-app "persp-other"
    (agent-workspace-test-app--persp
      (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
        (agent-workspace-open)
        (agent-workspace-leave)
        (should (equal (persp-name (agent-workspace-test-app--current-persp)) "main"))
        (delete-other-windows)
        (switch-to-buffer (get-buffer-create "left-file"))
        (set-window-buffer (split-window-right) (get-buffer-create "right-file"))
        (display-buffer-in-side-window (get-buffer-create "*side*") '((side . bottom)))
        (let ((before (mapcar (lambda (window) (buffer-name (window-buffer window))) (window-list nil 'nomini))))
          (should (equal (sort (copy-sequence before) #'string<) '("*side*" "left-file" "right-file")))
          ;; This file's stand-in stop kills a session's buffer with
          ;; persp-mode's questions on (session.el's doesn't).
          (let ((persp-kill-foreign-buffer-behaviour 'kill))
            (persp-kill "crew · persp-other"))
          (should-not (agent-workspace--app project))
          (should (eq (agent-workspace-agent-state ada) 'home))
          (should (equal (persp-name (agent-workspace-test-app--current-persp)) "main"))
          (should (equal (mapcar (lambda (window) (buffer-name (window-buffer window))) (window-list nil 'nomini))
                         before)))))))

(ert-deftest agent-workspace-app/entered-by-a-workspace-key ()
  "The crew's workspace entered from doom as Doom's workspace keys enter it
\(`persp-frame-switch'), not by `agent-workspace-open': q goes back to
doom, the second time too, and makes no main (nothing recorded, it made
one, showing the crew's windows)."
  (agent-workspace-test-app "by-key"
    (agent-workspace-test-app--persp
      (agent-workspace-test-app--crew '("ada" "builder"))
      (cl-flet ((workspace () (persp-name (agent-workspace-test-app--current-persp))))
        (persp-frame-switch "doom")
        (persp-kill "main" t)
        (agent-workspace-open)
        (agent-workspace-test-sleep 0.1)
        (agent-workspace-leave t)
        (should (equal (workspace) "doom"))
        (dotimes (_ 2)
          (persp-frame-switch (agent-workspace-workspace-name project))
          ;; Laid out as its workspace is shown (a timer).
          (agent-workspace-test-sleep 0.1)
          (should (agent-workspace-frame-p))
          (agent-workspace-leave t)
          (should (equal (workspace) "doom"))
          (should-not (member "main" (persp-names))))))))

(ert-deftest agent-workspace-app/left-its-workspace-gone ()
  "The workspace the crew's was entered from killed meanwhile: q goes to
the one left before it, else to any other there, and makes none."
  (agent-workspace-test-app "gone"
    (agent-workspace-test-app--persp
      (agent-workspace-test-app--crew '("ada" "builder"))
      (let ((crew (agent-workspace-workspace-name project)))
        (cl-flet ((workspace () (persp-name (agent-workspace-test-app--current-persp))))
          ;; main, web, then doom: the crew's entered from doom.
          (persp-frame-switch "web")
          (persp-frame-switch "doom")
          (agent-workspace-open)
          (agent-workspace-test-sleep 0.1)
          (persp-kill "doom" t)
          (agent-workspace-leave t)
          ;; web, left last, not main, made first.
          (should (equal (workspace) "web"))
          (should (seq-set-equal-p (persp-names) (list "none" "main" "web" crew)))
          ;; Entered from web, it and main killed: other, never used.
          (persp-add-new "other")
          (agent-workspace-open)
          (agent-workspace-test-sleep 0.1)
          (persp-kill '("web" "main") t)
          (agent-workspace-leave t)
          (should (equal (workspace) "other"))
          (should (seq-set-equal-p (persp-names) (list "none" "other" crew))))))))

(ert-deftest agent-workspace-app/left-with-no-other-workspace ()
  "No workspace there but the crew's and persp-mode's own (\"none\"): q
makes the main one, one window, showing no buffer of the crew's; whether
persp-mode gives a new workspace the windows the frame shows (Doom's
`persp-reset-windows-on-nil-window-conf') or one of them (its default)."
  (agent-workspace-test-app "alone"
    (agent-workspace-test-app--persp
      (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
        (dolist (reset '(nil t))
          (let ((persp-reset-windows-on-nil-window-conf reset))
            (agent-workspace-open)
            (agent-workspace-test-sleep 0.1)
            (should (cdr (window-list nil 'nomini)))
            (persp-kill "main" t)
            (agent-workspace-leave t)
            (should (equal (persp-name (agent-workspace-test-app--current-persp)) "main"))
            (should (seq-set-equal-p (persp-names) (list "none" "main" (agent-workspace-workspace-name project))))
            (should (= (length (window-list nil 'nomini)) 1))
            (should-not (memq (window-buffer) (cons (agent-workspace-agent-buffer ada)
                                                    (agent-workspace--app-buffers project))))
            (should (eq (window-buffer) (get-scratch-buffer-create)))))))))

(defun agent-workspace-test-app--quit (project)
  "Q in PROJECT's crew's issue list: what it said, the first first.
As written, its quotes not curved."
  (let ((said nil))
    (cl-letf (((symbol-function 'message)
               (lambda (format &rest args)
                 (when format (push (apply #'format format args) said)))))
      (with-current-buffer (agent-workspace--issues-buffer project)
        (agent-workspace-quit)))
    (nreverse said)))

(defmacro agent-workspace-test-app--kill-failing (times &rest body)
  "BODY with `persp-kill' failing its first TIMES calls, killing nothing;
killing after.  The workspaces it was called with in `kills', the last
first."
  (declare (indent 1))
  `(let* ((kill (symbol-function 'persp-kill))
          (fails ,times)
          (kills nil))
     (cl-letf (((symbol-function 'persp-kill)
                (lambda (names &rest args)
                  (push names kills)
                  (if (<= fails 0)
                      (apply kill names args)
                    (cl-decf fails)
                    (error "Stand-in failure")))))
       ,@body)))

(ert-deftest agent-workspace-app/quit-kills-its-workspace-at-the-second-try ()
  "Q says the crew is closed, as it always has.  Its workspace not killed
\(`persp-kill' failing once): it says the workspace's name and the error,
then kills it again, as SPC TAB d does (`persp-kill' once more without
Doom's `+workspace-kill'): no workspace of the crew's left."
  (agent-workspace-test-app "again"
    (agent-workspace-test-app--persp
      (let ((crew (agent-workspace-workspace-name project)))
        (agent-workspace-test-app--crew '("ada" "builder"))
        (agent-workspace-open)
        (should (equal (agent-workspace-test-app--quit project) '("The crew of again is closed")))
        (should-not (persp-get-by-name crew *persp-hash* nil))
        (agent-workspace-test-app--crew '("ken" "builder"))
        (agent-workspace-open)
        (agent-workspace-test-app--kill-failing 1
          (should (equal (agent-workspace-test-app--quit project)
                         '("The crew's workspace crew · again wasn't killed (Stand-in failure): killing it again"
                           "The crew of again is closed, its workspace crew · again killed at the second try")))
          (should (equal kills (list crew crew))))
        (should-not (persp-get-by-name crew *persp-hash* nil))
        (should (equal (persp-name (agent-workspace-test-app--current-persp)) "main"))))))

(ert-deftest agent-workspace-app/quit-kills-its-workspace-again-as-doom-does ()
  "Its workspace not killed, Doom's `+workspace-kill' there: Q kills it again
with it, as SPC TAB d does."
  (agent-workspace-test-app "doom"
    (agent-workspace-test-app--persp
      (let ((crew (agent-workspace-workspace-name project))
            (doom nil))
        (agent-workspace-test-app--crew '("ada" "builder"))
        (agent-workspace-open)
        (cl-letf (((symbol-function '+workspace-kill)
                   (lambda (name)
                     (push name doom)
                     (persp-kill name)
                     t)))
          (agent-workspace-test-app--kill-failing 1
            (should (equal (car (last (agent-workspace-test-app--quit project)))
                           "The crew of doom is closed, its workspace crew · doom killed at the second try"))
            (should (equal doom (list crew)))
            (should (equal kills (list crew crew)))))
        (should-not (persp-get-by-name crew *persp-hash* nil))))))

(ert-deftest agent-workspace-app/quit-its-workspace-not-killed ()
  "Its workspace not killed at the second try either: Q says so, the
workspace's name and the error, and not that the crew is closed.  Its
agents exited and its app closed all the same."
  (agent-workspace-test-app "stays"
    (agent-workspace-test-app--persp
      (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder")))
                  (crew (agent-workspace-workspace-name project)))
        (agent-workspace-open)
        (agent-workspace-test-app--kill-failing 2
          (should (equal (agent-workspace-test-app--quit project)
                         '("The crew's workspace crew · stays wasn't killed (Stand-in failure): killing it again"
                           "The crew of stays: its agents exited, but its workspace crew · stays wasn't killed (Stand-in failure)"))))
        (should (persp-get-by-name crew *persp-hash* nil))
        (should-not (agent-workspace--app project))
        (should (eq (agent-workspace-agent-state ada) 'home))
        (should (equal (persp-name (agent-workspace-test-app--current-persp)) "main"))
        (persp-kill crew)))))

(ert-deftest agent-workspace-app/quit-its-workspace-gone-is-no-failure ()
  "`persp-kill' signalling once the crew's workspace is gone: Q says the
crew is closed, and kills nothing again."
  (agent-workspace-test-app "gone-anyway"
    (agent-workspace-test-app--persp
      (let ((crew (agent-workspace-workspace-name project))
            (kill (symbol-function 'persp-kill))
            (kills nil))
        (agent-workspace-test-app--crew '("ada" "builder"))
        (agent-workspace-open)
        (cl-letf (((symbol-function 'persp-kill)
                   (lambda (names &rest args)
                     (push names kills)
                     (apply kill names args)
                     (error "Stand-in failure"))))
          (should (equal (agent-workspace-test-app--quit project) '("The crew of gone-anyway is closed"))))
        (should (equal kills (list crew)))
        (should-not (persp-get-by-name crew *persp-hash* nil))))))

(defun agent-workspace-test-app--saved-buffers (name)
  "The buffers workspace NAME's saved windows show: their names."
  (let ((names nil))
    (cl-labels ((walk (state)
                  (when (consp state)
                    (if (eq (car state) 'buffer)
                        (let ((buffer (cadr state)))
                          (push (if (bufferp buffer) (buffer-name buffer) buffer) names))
                      (walk (car state))
                      (walk (cdr state))))))
      (walk (persp-window-conf (persp-get-by-name name))))
    names))

(ert-deftest agent-workspace-app/a-file-shown-for-a-moment ()
  "A file shown from the app in a window excursion (a preview, anything
putting the windows back after): the frame still in the crew's workspace,
showing its windows; never in the one you came from showing the crew's,
saved as its own as you leave it (doom-pbk.216).  Shown from a minibuffer
\(its windows put back as it ends): not before it ends."
  (agent-workspace-test-app "moment"
    (agent-workspace-test-app--persp
      (agent-workspace-test-app--crew '("ada" "builder"))
      (switch-to-buffer (get-buffer-create "mine"))
      (agent-workspace-open)
      (agent-workspace-test-sleep 0.1)
      (let ((file (find-file-noselect (expand-file-name "README" project)))
            (issues (agent-workspace--issues-buffer project)))
        (cl-flet ((workspace () (persp-name (agent-workspace-test-app--current-persp))))
          (with-selected-window (get-buffer-window issues)
            (save-window-excursion (display-buffer file)))
          (agent-workspace-test-sleep 0.1)
          (should (equal (workspace) "crew · moment"))
          (should (agent-workspace-frame-p))
          (should (get-buffer-window issues))
          (should-not (get-buffer-window file))
          ;; Left: main shows its own windows.
          (agent-workspace-leave t)
          (should (equal (workspace) "main"))
          (should (equal (mapcar (lambda (window) (buffer-name (window-buffer window))) (window-list nil 'nomini))
                         '("mine")))
          ;; From a minibuffer: shown in the app till it ends.
          (agent-workspace-open)
          (agent-workspace-test-sleep 0.1)
          (cl-letf (((symbol-function 'minibuffer-depth) (lambda () 1)))
            (with-selected-window (get-buffer-window issues)
              (display-buffer file))
            (agent-workspace-test-sleep 0.6)
            (should (equal (workspace) "crew · moment"))
            (should (get-buffer-window file)))
          (should (agent-workspace-test-wait-for (lambda () (equal (workspace) "main")) 2))
          (should (get-buffer-window file))
          (should-not (get-buffer-window issues)))))))

(ert-deftest agent-workspace-app/the-window-found-put-back-as-it-was ()
  "The crew opened in its workspace twice and left (persp-mode putting its
windows in the frame's, its issue list a side window): the window the
test found, put back after it as ERT's window excursion around each test
puts it, no side window, which splits (doom-pbk.234)."
  (agent-workspace-test-app "found"
    (let ((found (selected-window)))
      (save-window-excursion
        (agent-workspace-test-app--persp
          (agent-workspace-test-app--crew '("ada" "builder"))
          (dotimes (_ 2)
            (agent-workspace-open)
            ;; Its layout as its workspace is shown (a timer) done.
            (agent-workspace-test-sleep 0.1)
            (agent-workspace-leave t))))
      (should (eq (selected-window) found))
      (should-not (window-parameter found 'window-side))
      (should (window-live-p (split-window-right))))))

(ert-deftest agent-workspace-app/a-side-window-alone-reset-plain ()
  "The one window left a side window (put back as it was when a workspace
made it one): the next test's reset makes it a plain one, which splits
\(doom-pbk.234)."
  (agent-workspace-test-with-reset
    (set-window-parameter nil 'window-side 'left)
    (set-window-parameter nil 'window-slot 0)
    (agent-workspace-test-reset)
    (should-not (window-parameter nil 'window-side))
    (should (window-live-p (split-window-right)))))

(ert-deftest agent-workspace-app/a-file-opened-from-the-app ()
  "A file opened from an agent's pane (a link in its reply: `find-file',
then its line): in the workspace you came from once the command is over,
selected, at that line; the app left, the crew going on, its windows as
they were when you come back.  Shown, not selected (`display-buffer'):
there too, the cursor where it was (doom-pbk.216)."
  (agent-workspace-test-app "opened"
    (agent-workspace-test-app--persp
      (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
        (with-temp-file (expand-file-name "notes" project)
          (dotimes (i 50) (insert (format "line %d\n" (1+ i)))))
        (switch-to-buffer (get-buffer-create "mine"))
        (agent-workspace-open)
        ;; Its layout as its workspace is shown (a timer) done.
        (agent-workspace-test-sleep 0.1)
        (let ((notes (expand-file-name "notes" project))
              (session (agent-workspace-agent-buffer ada)))
          (cl-flet ((workspace () (persp-name (agent-workspace-test-app--current-persp))))
            (select-window (get-buffer-window session))
            (find-file notes)
            (goto-char (point-min))
            (forward-line 29)
            (should (agent-workspace-test-wait-for (lambda () (equal (workspace) "main"))))
            (should-not (agent-workspace-frame-p))
            (should (eq (window-buffer) (get-file-buffer notes)))
            (should (= (with-current-buffer (window-buffer) (line-number-at-pos (window-point))) 30))
            (should (eq (agent-workspace-agent-state ada) 'desk))
            ;; The crew's windows saved as they were as it was left: ada's
            ;; session in her pane (persp-mode had switched it to the file
            ;; as it was found).
            (let ((saved (agent-workspace-test-app--saved-buffers "crew · opened")))
              (should (member (buffer-name session) saved))
              (should-not (member "notes" saved)))
            ;; Back in the app: ada's pane shows her session, not the file.
            (agent-workspace-open)
            (agent-workspace-test-sleep 0.1)
            (should (get-buffer-window session))
            (should-not (get-buffer-window (get-file-buffer notes)))
            ;; Shown, not selected.
            (let ((readme (find-file-noselect (expand-file-name "README" project))))
              (with-selected-window (get-buffer-window session)
                (display-buffer readme))
              (should (agent-workspace-test-wait-for (lambda () (equal (workspace) "main"))))
              (should (get-buffer-window readme))
              (should-not (eq (window-buffer) readme)))))))))

(ert-deftest agent-workspace-app/two-crews-of-one-folder-name ()
  "Two projects named web (a/web, b/web), a crew each: each its own
workspace (the second's name telling them apart: crew · b/web), SPC o w
and its workspace killed acting on its own; each its own stage hint
\(doom-pbk.160: one workspace, the second opened in the first's)."
  (agent-workspace-test-app "same-name"
    (let* ((a (agent-workspace-test-app--project "a/web"))
           (b (agent-workspace-test-app--project "b/web")))
      (agent-workspace-test-app--persp
        (let ((ada (let ((default-directory a)) (agent-workspace-create :role "builder" :name "ada")))
              (bob (let ((default-directory b)) (agent-workspace-create :role "builder" :name "bob"))))
          (let ((default-directory a)) (agent-workspace-open))
          (should (equal (persp-name (agent-workspace-test-app--current-persp)) "crew · web"))
          (should (equal (frame-parameter nil 'agent-workspace) (agent-workspace--root a)))
          (agent-workspace-leave)
          (let ((default-directory b)) (agent-workspace-open))
          (should (equal (persp-name (agent-workspace-test-app--current-persp)) "crew · b/web"))
          (should (equal (frame-parameter nil 'agent-workspace) (agent-workspace--root b)))
          (should-not (eq (agent-workspace--hint-buffer a) (agent-workspace--hint-buffer b)))
          (agent-workspace-leave)
          ;; a's again: its own.
          (let ((default-directory a)) (agent-workspace-open))
          (agent-workspace-test-sleep 0.1)
          (should (equal (persp-name (agent-workspace-test-app--current-persp)) "crew · web"))
          (should (equal (frame-parameter nil 'agent-workspace) (agent-workspace--root a)))
          (agent-workspace-leave)
          ;; b's killed: b's crew closed, a's on.
          (let ((persp-kill-foreign-buffer-behaviour 'kill))
            (persp-kill "crew · b/web"))
          (should-not (agent-workspace--app b))
          (should (eq (agent-workspace-agent-state bob) 'home))
          (should (agent-workspace--app a))
          (should (eq (agent-workspace-agent-state ada) 'desk)))))))

(ert-deftest agent-workspace-app/quit-leaves-no-process ()
  "Q with real (stand-in) agents, one working: no question, every agent
exits, none of their processes left; back in the workspace you came from."
  (agent-workspace-test-with-reset
    (let* ((project (agent-workspace-test-app--project "quit"))
           (default-directory project)
           (agent-workspace-exit-timeout 1)
           (log (expand-file-name "awa/quit.log" agent-workspace-test-tmp))
           (process-environment (cons (concat "MOCK_ACP_LOG=" log) process-environment)))
      (ignore-errors (delete-file log))
      (agent-workspace-test-frame-size 160 40)
      (cl-letf (((symbol-function 'agent-workspace--issues-refresh) #'ignore)
                ((symbol-function 'y-or-n-p) (lambda (&rest args) (error "Asked: %S" args))))
        (agent-workspace-test-app--persp
          (let* ((ada (agent-workspace-create :role "builder" :name "ada" :kind 'mock))
                 (ken (agent-workspace-create :role "builder" :name "ken" :kind 'mock)))
            (let ((end (+ (float-time) 20)))
              (while (and (not (eq (agent-workspace-agent-state ken) 'desk)) (< (float-time) end))
                (accept-process-output nil 0.05)))
            (agent-workspace-open)
            (agent-workspace-send ada "hold" :submit t)
            (let ((end (+ (float-time) 10)))
              (while (and (not (eq (agent-workspace-agent-state ada) 'working)) (< (float-time) end))
                (accept-process-output nil 0.05)))
            (let ((pids (cl-loop for entry in (agent-workspace-test-json-lines log)
                                 when (plist-get entry :start)
                                 collect (plist-get (plist-get entry :start) :pid))))
              (should (= (length pids) 2))
              (with-current-buffer (agent-workspace--issues-buffer project)
                (agent-workspace-quit))
              (should (equal (persp-name (agent-workspace-test-app--current-persp)) "main"))
              (should-not (persp-get-by-name "crew · quit" *persp-hash* nil))
              (should-not (agent-workspace-crews))
              (should-not (seq-some (lambda (agent) (buffer-live-p (agent-workspace-agent-buffer agent)))
                                    (list ada ken)))
              (let ((end (+ (float-time) 10)))
                (while (and (seq-some #'process-attributes pids) (< (float-time) end))
                  (accept-process-output nil 0.1)))
              (should-not (seq-some (lambda (pid)
                                      (when-let* ((attributes (process-attributes pid)))
                                        (not (member (alist-get 'state attributes) '("Z" "X")))))
                                    pids)))))))))

;; ====== NO TIMER WHILE HIDDEN ======

(ert-deftest agent-workspace-app/a-tick-draws-only-the-times ()
  "While an agent works: a tick draws its bar's time again, not the issue
list nor every mode line; each second in a turn's first minute, then at
the next minute; with 100 issues, under 5 ms, no folder's true name worked
out and the role files checked once (under load their system calls took it
past 5 ms). A usage change draws its lines only (doom-pbk.69,
doom-pbk.141)."
  (agent-workspace-test-app "tick"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
      (agent-workspace-open t)
      (with-current-buffer (agent-workspace--issues-buffer project)
        (setq agent-workspace--issues-data
              (agent-workspace--issues-parse
               project
               (list :all (cl-loop for i from 1 to 100
                                   collect `((id . ,(format "p-%d" i)) (title . ,(format "Issue number %d, a title" i))
                                             (status . "open") (priority . 2) (labels "build")))
                     :ready (cl-loop for i from 1 to 100 collect `((id . ,(format "p-%d" i))))
                     :done nil)))
        (agent-workspace--issues-redraw project))
      (setf (agent-workspace-agent-state ken) 'working
            (agent-workspace-agent-since ken) (- (float-time) 10.3))
      (agent-workspace--changed ken 'state)
      ;; Its first minute: a tick in under a second.
      (should (timerp agent-workspace--timer))
      (should (< 0 (float-time (time-subtract (timer--time agent-workspace--timer) nil)) 1.01))
      (let ((issues 0) (all 0))
        (cl-letf* ((redraw (symbol-function 'agent-workspace--issues-redraw))
                   ((symbol-function 'agent-workspace--issues-redraw)
                    (lambda (&rest args) (cl-incf issues) (apply redraw args)))
                   (force (symbol-function 'force-mode-line-update))
                   ((symbol-function 'force-mode-line-update)
                    (lambda (&optional every) (when every (cl-incf all)) (funcall force every))))
          (setf (agent-workspace-agent-since ken) (- (float-time) 125))
          ;; No file looked at but the role folders, once at most (not at
          ;; all if checked within the second): no true name worked out
          ;; (system calls a busy machine slows).
          (let ((truenames 0) (listed 0))
            (cl-letf* ((truename (symbol-function 'file-truename))
                       ((symbol-function 'file-truename)
                        (lambda (&rest args) (cl-incf truenames) (apply truename args)))
                       (list-files (symbol-function 'directory-files))
                       ((symbol-function 'directory-files)
                        (lambda (&rest args) (cl-incf listed) (apply list-files args))))
              (agent-workspace--tick))
            (should (= truenames 0))
            (should (<= listed (length (agent-workspace--role-places project)))))
          (should (< (agent-workspace-test-app--fastest #'agent-workspace--tick) 0.005))
          (should (string-search "2m" (with-current-buffer (agent-workspace--bar-buffer ken) (buffer-string))))
          ;; Past its first minute: the next at the next minute.
          (should (< 50 (float-time (time-subtract (timer--time agent-workspace--timer) nil)) 56))
          ;; Its context's usage: its lines only.
          (agent-workspace--changed ken 'usage)
          (should (= issues 0))
          (should (= all 0))))
      (ignore ada))))

(ert-deftest agent-workspace-app/a-tick-draws-only-the-working-agents-lines ()
  "A tick draws again the lines of the agents working only, whose turn's
time they show: another agent's bar isn't drawn again, its pane's header
line is kept."
  (agent-workspace-test-app "tick-working"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-app--crew '("ada" "builder") '("ken" "builder"))))
      (agent-workspace-open t)
      (let* ((open (agent-workspace--app-open (agent-workspace--app project)))
             (other (car (remq open (list ada ken))))
             (pane (get-buffer-window (agent-workspace-agent-buffer open)))
             (drawn nil))
        (should pane)
        (should (get-buffer-window (agent-workspace--bar-buffer other)))
        (cl-letf* ((draw (symbol-function 'agent-workspace--bar-draw))
                   ((symbol-function 'agent-workspace--bar-draw)
                    (lambda (window) (push (agent-workspace--window-agent window) drawn) (funcall draw window))))
          (with-selected-window pane
            ;; The folded agent works: its bar drawn again, the open pane's
            ;; header line kept.
            (setf (agent-workspace-agent-state other) 'working
                  (agent-workspace-agent-since other) (- (float-time) 10.3))
            (let ((first (agent-workspace--pane-header)))
              (agent-workspace--tick)
              (should (equal drawn (list other)))
              (should (eq (agent-workspace--pane-header) first)))
            ;; The open pane's agent works, the folded one no longer: its
            ;; header line made again, no bar drawn.
            (setf (agent-workspace-agent-state other) 'desk
                  (agent-workspace-agent-since other) nil
                  (agent-workspace-agent-state open) 'working
                  (agent-workspace-agent-since open) (- (float-time) 10.3))
            (setq drawn nil)
            (let ((first (agent-workspace--pane-header)))
              (agent-workspace--tick)
              (should-not drawn)
              (should-not (eq (agent-workspace--pane-header) first)))))))))

(ert-deftest agent-workspace-app/no-timer-while-hidden ()
  "The turns' times tick while the app is shown with an agent working, not
once it's left."
  (agent-workspace-test-app "timer"
    (pcase-let ((`(,ada) (agent-workspace-test-app--crew '("ada" "builder"))))
      (agent-workspace-open t)
      (setf (agent-workspace-agent-since ada) (float-time)
            (agent-workspace-agent-state ada) 'working)
      (agent-workspace--tick)
      (should (timerp agent-workspace--timer))
      (agent-workspace-leave)
      (agent-workspace--tick)
      (should-not agent-workspace--timer))))

(provide 'agent-workspace-app-tests)

;;; agent-workspace-app-tests.el ends here
