;;; agent-workspace-minimap-tests.el --- Tests for Agent workspace: minimap  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-minimap.el: the crew's minimap under the issue list.
;; Its lanes from what the agents did (activity.el's, stood in for), drawn
;; again as they do things (a burst: once), not while it's hidden; m hides it,
;; crew.json keeps that; RET, o, d on a lane and on a conflict; each agent's
;; role's icon after its avatar; a cell a column, every │ at the same one, no
;; line past the window's edge. Agents' sessions plain buffers (no agent
;; runs); bd not run. A terminal's glyphs (batch); a glyph drawn wider stood
;; in for, its width stubbed.

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defun agent-workspace-test-minimap--git (&rest args)
  (with-temp-buffer
    (unless (eql 0 (apply #'call-process "git" nil t nil args))
      (error "git %S: %s" args (buffer-string)))
    (string-trim (buffer-string))))

(defun agent-workspace-test-minimap--project (name)
  "A git repository NAME in the temp folder, with a commit (README,
src/a.el): its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awm/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory (expand-file-name "src" dir) t)
    (let ((default-directory dir))
      (agent-workspace-test-minimap--git "init" "-q" "-b" "main")
      (write-region "hello\n" nil "README")
      (write-region "(a)\n(b)\n(c)\n(d)\n" nil "src/a.el")
      (agent-workspace-test-minimap--git "add" ".")
      (agent-workspace-test-minimap--git "-c" "user.name=Test" "-c" "user.email=test@example.com" "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defmacro agent-workspace-test-minimap (name &rest body)
  "BODY in a new project NAME (`project'), a frame 220x40, no app or crew
before or after; agents' sessions plain buffers, at the desk; bd not run;
the minimap shown (as by default)."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-minimap--project ,name))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--minimap-shown (make-hash-table :test #'equal))
            (agent-workspace--minimap-measured (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace-minimap t))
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
           (when (agent-workspace--app project) (agent-workspace--close-app project))
           (agent-workspace-close-all))))))

(defun agent-workspace-test-minimap--windows ()
  "The frame's windows: (BUFFER-NAME WIDTH HEIGHT), from its first."
  (mapcar (lambda (window) (list (buffer-name (window-buffer window))
                                 (window-total-width window) (window-total-height window)))
          (window-list nil 'nomini (frame-first-window))))

(defun agent-workspace-test-minimap--text (project)
  "PROJECT's minimap as drawn, without properties."
  (with-current-buffer (agent-workspace--minimap-buffer project)
    (buffer-substring-no-properties (point-min) (point-max))))

(defun agent-workspace-test-minimap--tool (agent kind &optional file line)
  "AGENT's tool call of KIND (ACP's), at FILE (in its worktree) and LINE."
  (agent-workspace--activity-event
   agent `((:event . tool-call-update)
           (:data . ((:tool-call . ((:kind . ,kind)
                                    (:locations . ,(and file (vector `((path . ,(expand-file-name
                                                                                 file (agent-workspace-agent-worktree agent)))
                                                                       (line . ,line))))))))))))

(defun agent-workspace-test-minimap--turn (agent &optional since)
  "AGENT at work, its turn started SINCE (a `float-time', default now), as a
prompt sent starts it: its tool calls' files from then on shown."
  (agent-workspace--set-state agent 'working)
  (setf (agent-workspace-agent-since agent) (or since (float-time))))

(defun agent-workspace-test-minimap--event (agent event &optional data)
  "AGENT's session emits EVENT (agent-shell's) with DATA: its state follows
\(core.el's handler: a prompt sent starts its turn)."
  (agent-workspace--event agent `((:event . ,event) (:data . ,data))))

(defmacro agent-workspace-test-minimap--wide (&rest body)
  "BODY with ✎ drawn a column wider than it is (a font without it: another
font's, wider), its cells' glyphs measured afresh."
  (declare (indent 0))
  `(let ((agent-workspace--minimap-measured (make-hash-table :test #'eq :weakness 'key)))
     (cl-letf* ((width (symbol-function 'string-pixel-width))
                ((symbol-function 'string-pixel-width)
                 (lambda (text &rest args)
                   (+ (apply width text args) (* (frame-char-width) (cl-count ?✎ text))))))
       ,@body)))

(defun agent-workspace-test-minimap--bar (lane)
  "LANE's │: how far in it's drawn (the space before it aligned), and that
space's display."
  (let ((at (string-search "│" lane)))
    (list (string-pixel-width (substring lane 0 at)) (get-text-property (1- at) 'display lane))))

(defun agent-workspace-test-minimap--goto (project text)
  "Point (and the minimap's window's) at the line with TEXT in PROJECT's
minimap; its buffer current."
  (set-buffer (agent-workspace--minimap-buffer project))
  (goto-char (point-min))
  (should (search-forward text nil t))
  (beginning-of-line)
  (when-let* ((window (get-buffer-window (current-buffer))))
    (set-window-point window (point))))

(defconst agent-workspace-test-minimap--twelve
  '(("ada" "builder") ("sam" "investigator") ("kim" "reviewer") ("bo" "builder")
    ("cy" "builder") ("di" "builder") ("ed" "investigator") ("fay" "reviewer")
    ("gus" "tester") ("hal" "tester") ("ivy" "designer") ("jo" "planner"))
  "Twelve agents (NAME ROLE), no role past its most.")

(defun agent-workspace-test-minimap--crew (n &optional from)
  "The first N of `agent-workspace-test-minimap--twelve' made, but the
FROM first (made already): the agents made."
  (mapcar (lambda (spec) (agent-workspace-create :role (cadr spec) :name (car spec)))
          (nthcdr (or from 0) (seq-take agent-workspace-test-minimap--twelve n))))

(defun agent-workspace-test-minimap--rows (project)
  "The rows of PROJECT's minimap's window."
  (window-total-height (get-buffer-window (agent-workspace--minimap-buffer project))))

;; ====== TESTS ======

(ert-deftest agent-workspace-minimap/under-the-issues ()
  "Under the issue list, as tall as its lines (one agent: its lane, its
header line and padding, nothing under the lane); m hides it (the issues the whole column) and shows it again;
crew.json keeps it hidden, and a crew started again from it opens without
it."
  (agent-workspace-test-minimap "under"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-open t)
    (let ((windows (agent-workspace-test-minimap--windows)))
      (should (equal (nth 0 windows) '("*issues · under*" 50 36)))
      (should (equal (nth 1 windows) '("*minimap · under*" 50 3))))
    (with-current-buffer (agent-workspace--issues-buffer project)
      (agent-workspace-minimap-toggle))
    (should (equal (nth 0 (agent-workspace-test-minimap--windows)) '("*issues · under*" 50 39)))
    (should-not (get-buffer-window (agent-workspace--minimap-buffer project)))
    (agent-workspace-crew-save project)
    (should (string-search "\"minimap\": false" (with-temp-buffer
                                              (insert-file-contents (agent-workspace--crew-path project))
                                              (buffer-string))))
    (with-current-buffer (agent-workspace--issues-buffer project)
      (agent-workspace-minimap-toggle))
    (should (equal (nth 1 (agent-workspace-test-minimap--windows)) '("*minimap · under*" 50 3)))
    (with-current-buffer (agent-workspace--issues-buffer project)
      (agent-workspace-minimap-toggle))
    ;; Closed, then started again from crew.json: hidden as it was.
    (agent-workspace-crew-save project)
    (with-current-buffer (agent-workspace--issues-buffer project)
      (agent-workspace-quit))
    (clrhash agent-workspace--minimap-shown)
    (agent-workspace-open t)
    (should (agent-workspace-agent "ada" project))
    (should-not (seq-find (lambda (window) (string-prefix-p "*minimap" (car window))) (agent-workspace-test-minimap--windows)))))

(ert-deftest agent-workspace-minimap/as-wide-as-the-issues ()
  "The minimap in the issue list's column, as wide as it: a share of the
frame (`agent-workspace-issues-share'), 71 columns in a frame 237 wide,
50 in one 160 wide (doom-pbk.202)."
  (agent-workspace-test-minimap "share"
    (agent-workspace-create :role "builder" :name "ada")
    (let ((agent-workspace-issues-share 0.3))
      (agent-workspace-test-frame-size 237 40)
      (agent-workspace-open t)
      (let ((windows (agent-workspace-test-minimap--windows)))
        (should (equal (nth 0 windows) '("*issues · share*" 71 36)))
        (should (equal (nth 1 windows) '("*minimap · share*" 71 3))))
      (agent-workspace-test-frame-size 160 40)
      (agent-workspace-layout (agent-workspace--app project))
      (let ((windows (agent-workspace-test-minimap--windows)))
        (should (equal (nth 0 windows) '("*issues · share*" 50 36)))
        (should (equal (nth 1 windows) '("*minimap · share*" 50 3)))))))

(ert-deftest agent-workspace-minimap/no-room-for-it ()
  "m in a frame too low for the minimap (a terminal's 24 rows, twelve
agents, none at work: its 10 lanes, header line and padding): refused,
saying how many rows it needs, nothing changed; hiding it works anywhere
\(doom-pbk.87, doom-pbk.130)."
  (agent-workspace-test-minimap "no-room"
    (agent-workspace-test-minimap--crew 12)
    (agent-workspace-open t)
    (with-current-buffer (agent-workspace--issues-buffer project)
      (agent-workspace-minimap-toggle))
    (should-not (agent-workspace-minimap-shown-p project))
    (agent-workspace-test-frame-size 80 24)
    (agent-workspace-layout (agent-workspace--app project))
    (with-current-buffer (agent-workspace--issues-buffer project)
      (should (string-match-p "\\`No room for the minimap: it needs 24 rows, the frame has [0-9]+\\'"
                              (cadr (should-error (agent-workspace-minimap-toggle) :type 'user-error)))))
    (should-not (agent-workspace-minimap-shown-p project))))

(ert-deftest agent-workspace-minimap/as-tall-as-its-lines ()
  "The minimap as tall as its lines, its header line above them, a blank
line under them (a terminal's padding: none above, its first line a lane):
no agents, its one line; a lane an agent, growing as they come and shrinking
as one's forgotten; nothing under them, quiet agents' too; at most
`agent-workspace-minimap-lines' lanes (10), then they scroll, only those
shown drawn, nothing under them. Its own change: the
app's sizes taken, not a border dragged (doom-pbk.123, doom-pbk.125,
doom-pbk.130, doom-pbk.139)."
  (agent-workspace-test-minimap "tall"
    (let ((app (agent-workspace-open t)))
      (cl-flet ((drawn ()
                  (agent-workspace--minimap-draw project)
                  (should (equal (agent-workspace--app-sizes app) (agent-workspace--sizes-now (selected-frame))))
                  (agent-workspace-test-minimap--rows project)))
        (should (= (agent-workspace-test-minimap--rows project) 3))
        (should (equal (agent-workspace-test-minimap--text project) "  No agents yet.\n"))
        (let ((agents (agent-workspace-test-minimap--crew 3)))
          ;; Three quiet: their lanes of dots, nothing under them.
          (should (= (drawn) 5))
          (should (equal (agent-workspace-test-minimap--shown project) '("ADA" "sam" "kim")))
          ;; ada reads: as tall.
          (agent-workspace-test-minimap--tool (car agents) "read" "README" 1)
          (should (= (drawn) 5))
          (should (equal (agent-workspace-test-minimap--shown project) '("ADA" "sam" "kim"))))
        ;; Twelve: 10 lanes drawn, nothing under them, the rest scrolled to.
        (agent-workspace-test-minimap--crew 12 3)
        (should (= (length (agent-workspace-agents project)) 12))
        (should (= (drawn) 12))
        (should (= (agent-workspace--lanes project) 10))
        (with-current-buffer (agent-workspace--minimap-buffer project)
          (should (= (count-lines (point-min) (point-max)) 10)))
        (should (= (length (agent-workspace-test-minimap--shown project)) 10))
        ;; Four forgotten: 8 lanes.
        (dolist (name '("fay" "gus" "hal" "ivy"))
          (agent-workspace-forget (agent-workspace-agent name project) 'keep))
        (should (= (drawn) 10))))))

(defun agent-workspace-test-minimap--shown (project)
  "PROJECT's minimap's lines as drawn: a lane its agent's name, the
cursor's in capitals; any other line not blank, trimmed (an axis or a
legend under the lanes)."
  (with-current-buffer (agent-workspace--minimap-buffer project)
    (let ((at (window-point (get-buffer-window (current-buffer))))
          (lines nil))
      (save-excursion
        (goto-char (point-min))
        (while (not (eobp))
          (let ((agent (get-text-property (point) 'agent-workspace-minimap-agent))
                (text (string-trim (buffer-substring-no-properties (point) (line-end-position)))))
            (cond (agent (push (if (= (line-number-at-pos at) (line-number-at-pos))
                                   (upcase (agent-workspace-agent-name agent))
                                 (agent-workspace-agent-name agent))
                               lines))
                  ((not (string-empty-p text)) (push text lines))))
          (forward-line 1)))
      (nreverse lines))))

(ert-deftest agent-workspace-minimap/past-10-lanes-they-scroll ()
  "Twelve agents: 10 lanes drawn, nothing under them, the window never
scrolled (it scrolled them all, its padding off its top), in the crew's
order. j past the tenth: the lanes from the second, the cursor
on the eleventh; to the last and back to the first; drawn again, the cursor's agent's lanes
kept. The wheel scrolls them a lane a notch, the cursor kept on its lane,
on the nearest shown if it's gone; at either end, nothing (doom-pbk.139)."
  (agent-workspace-test-minimap "scroll"
    (agent-workspace-test-minimap--crew 12)
    (agent-workspace-open t)
    (agent-workspace--minimap-draw project)
    (let* ((window (get-buffer-window (agent-workspace--minimap-buffer project)))
           (order (mapcar #'agent-workspace-agent-name (agent-workspace--ordered project))))
      (cl-flet ((names (from to at)
                  ;; The crew's names, in its order, from FROM to TO, the AT-th
                  ;; in capitals.
                  (seq-map-indexed (lambda (name i) (if (= (+ from i) at) (upcase name) name))
                                   (seq-subseq order from to)))
                (wheel (event)
                  (agent-workspace-lanes-wheel
                   `(,event (,window ,(window-point window) (0 . 0) 0)))))
        (should (equal (agent-workspace-test-minimap--shown project) (names 0 10 0)))
        (with-selected-window window
          (agent-workspace-minimap-next 9)
          (should (equal (agent-workspace-test-minimap--shown project) (names 0 10 9)))
          (agent-workspace-minimap-next)
          (should (equal (agent-workspace-test-minimap--shown project) (names 1 11 10)))
          (should (= (window-start window) (point-min)))
          (agent-workspace-minimap-next 5)
          (should (equal (agent-workspace-test-minimap--shown project) (names 2 12 11)))
          ;; Drawn again (an agent did something): as it was.
          (agent-workspace--minimap-draw project)
          (should (equal (agent-workspace-test-minimap--shown project) (names 2 12 11)))
          (agent-workspace-minimap-previous 11)
          (should (equal (agent-workspace-test-minimap--shown project) (names 0 10 0)))
          ;; k on the first, nowhere to go.
          (agent-workspace-minimap-previous)
          (should (equal (agent-workspace-test-minimap--shown project) (names 0 10 0))))
        ;; The wheel: the first lane scrolled off, the cursor on the second.
        (wheel 'wheel-up)
        (should (equal (agent-workspace-test-minimap--shown project) (names 0 10 0)))
        (wheel 'wheel-down)
        (should (equal (agent-workspace-test-minimap--shown project) (names 1 11 1)))
        (wheel 'wheel-down)
        (wheel 'wheel-down)
        (should (equal (agent-workspace-test-minimap--shown project) (names 2 12 2)))
        (wheel 'wheel-up)
        (should (equal (agent-workspace-test-minimap--shown project) (names 1 11 2)))
        ;; The wheel's key on its lines, before smooth scrolling's.
        (with-current-buffer (window-buffer window)
          (should (eq (lookup-key (get-text-property (point-min) 'keymap) [wheel-down])
                      #'agent-workspace-lanes-wheel)))))))

(ert-deftest agent-workspace-minimap/a-role-changed ()
  "An asleep agent's role changed (no session to start again: no state
change): the minimap drawn again in the new order, with its new role's
icon, and the issue list too, the flag on its role's issues gone
\(doom-pbk.155: both as they were until another agent's event)."
  (agent-workspace-test-minimap "role"
    (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
           (kim (agent-workspace-create :role "reviewer" :name "kim"))
           (app (agent-workspace-open t))
           (lanes (lambda () (let ((text (agent-workspace-test-minimap--text project)))
                               (list (string-search "▌A" text) (string-search "▌K" text))))))
      ;; kim there for its lane, not read.
      (ignore app kim)
      (agent-workspace-sleep ada)
      (with-current-buffer (agent-workspace--issues-buffer project)
        (setq agent-workspace--issues-data
              (agent-workspace--issues-parse
               project (list :all '(((id . "t-1") (title . "Test it") (status . "open") (labels "test")))
                             :ready '(((id . "t-1")))
                             :done nil)))
        (agent-workspace--issues-redraw project)
        (should (string-search "nobody in the crew takes these" (buffer-string))))
      (agent-workspace--minimap-draw project)
      (should (apply #'< (funcall lanes)))
      (agent-workspace-set-role ada "tester")
      (should (eq (agent-workspace-agent-state ada) 'asleep))
      (should (agent-workspace-test-wait-for (lambda () (apply #'> (funcall lanes))) 3))
      (with-current-buffer (agent-workspace--issues-buffer project)
        (should-not (string-search "nobody in the crew takes these" (buffer-string)))))))

(ert-deftest agent-workspace-minimap/the-lanes ()
  "A line for each agent, in the crew's order: one that did something its
avatar and role's icon, a cell a minute (what it did most), its state's
glyph, where it is now (its file and line, what it asks); a quiet one its
cells all ·, no name (on hover only), its state in words; a file two agents
changed, ⚠, the last line: nothing under it (doom-pbk.91, doom-pbk.130)."
  (agent-workspace-test-minimap "lanes"
    (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
           (sam (agent-workspace-create :role "investigator" :name "sam"))
           (ken (agent-workspace-create :role "builder" :name "ken"))
           (now (float-time)))
      ;; ada at work, its turn started 10 minutes ago.
      (agent-workspace-test-minimap--turn ada (- now 600))
      ;; Drawn by the same clock: no minute starting between.
      (cl-letf (((symbol-function 'float-time) (lambda (&rest _) now)))
        (setq now (- (float-time) 180))
        (agent-workspace-test-minimap--tool ada "read" "README" 1)
        (agent-workspace-test-minimap--tool ada "search")
        (setq now (+ now 180))
        (agent-workspace-test-minimap--tool ada "read" "src/a.el" 2)
        (agent-workspace-test-minimap--tool ada "edit" "src/a.el" 3)
        (agent-workspace-test-minimap--tool sam "execute")
        (agent-workspace-test-minimap--tool sam "read" "src/a.el" 1)
        (agent-workspace--set-state sam 'hand)
        (setf (agent-workspace-agent-ask sam) '(:kind permission :title "npm install"))
        (agent-workspace--add-changed ada '("src/a.el"))
        (agent-workspace--add-changed sam '("src/a.el" "README"))
        (agent-workspace-open t)
        (let ((lines (split-string (agent-workspace-test-minimap--text project) "\n")))
          ;; ada, a builder (⚙): read 3 minutes ago, edited now; working, at
          ;; src/a.el:3.
          (should (string-match-p (concat "\\`  ?▌A ⚙   " (make-string (- agent-workspace-activity-minutes 4) ?·)
                                          "≡··\\+ │ ⚙  ?src/a\\.el:3\\'")
                                  (nth 0 lines)))
          ;; ken, a builder too, quiet: its cells all ·, its state in words;
          ;; its name only on hover.
          (should (string-match-p (concat "\\`  ?▌K ⚙   " (make-string agent-workspace-activity-minutes ?·)
                                          " │ ○  ?at the desk\\'")
                                  (nth 1 lines)))
          (should-not (string-search "ken" (nth 1 lines)))
          ;; sam, an investigator (⌕): ran a command now (over a read), its hand
          ;; raised; what it asks 4 columns shorter for its icon and its ↻'s.
          (should (string-match-p "▌S ⌕   ·+> │ !  ?wants to use npm i…" (nth 2 lines)))
          (should (string-match-p "⚠ ada \\+ sam: src/a\\.el" (nth 3 lines)))
          (should-not (string-search "quiet" (agent-workspace-test-minimap--text project)))
          ;; Its padding, a terminal's: a blank line under them.
          (should (equal (nth 4 lines) ""))
          (should (= (length lines) 5)))
        ;; Every line's │ at the same column, a space aligned to it.
        (let ((lanes (with-current-buffer (agent-workspace--minimap-buffer project)
                       (split-string (buffer-string) "\n"))))
          (should (equal (agent-workspace-test-minimap--bar (nth 0 lanes))
                         (list (+ 9 agent-workspace-activity-minutes)
                               `(space :align-to ,(+ 9 agent-workspace-activity-minutes)))))
          (should (equal (agent-workspace-test-minimap--bar (nth 1 lanes)) (agent-workspace-test-minimap--bar (nth 0 lanes))))
          (should (equal (agent-workspace-test-minimap--bar (nth 2 lanes)) (agent-workspace-test-minimap--bar (nth 0 lanes))))))
      (ignore ken))))

(ert-deftest agent-workspace-minimap/a-held-agent-s-lane ()
  "Held behind main at rest: a ⚠ in its role's icon's place, in the warning
face, why on hover after its name and role (its avatar's still its name
and role); its │ in the others' column, wide and narrow; its lane drawn
again as it's held and as it's free, its icon back then."
  (agent-workspace-test-minimap "held"
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (ken (agent-workspace-create :role "builder" :name "ken"))
          (why "stays on agent/ken, behind main: it holds commits main hasn't"))
      (agent-workspace-open t)
      (agent-workspace--held-set ken why)
      (dolist (width '(80 33))
        (let ((lane (agent-workspace--minimap-lane ken width))
              (other (agent-workspace--minimap-lane ada width)))
          (should (string-prefix-p " ▌K ⚠ " (substring-no-properties lane)))
          (should (<= (string-width lane) width))
          (should (equal (agent-workspace-test-minimap--bar lane) (agent-workspace-test-minimap--bar other)))
          (let ((at (string-search "⚠" lane)))
            (should (equal (get-text-property at 'help-echo lane) (concat "ken · builder: " why)))
            (should (equal (get-text-property (1+ at) 'help-echo lane) (concat "ken · builder: " why)))
            (should (memq 'warning (ensure-list (get-text-property at 'face lane)))))
          (should (equal (get-text-property 1 'help-echo lane) "ken · builder"))
          (should-not (string-search "⚠" (agent-workspace--minimap-lane ada width)))))
      (should (agent-workspace-test-wait-for
               (lambda () (string-match-p "^  ?▌K ⚠ " (agent-workspace-test-minimap--text project)))
               5))
      (agent-workspace--held-set ken nil)
      (should (string-prefix-p " ▌K ⚙ " (substring-no-properties (agent-workspace--minimap-lane ken 80))))
      (should (agent-workspace-test-wait-for
               (lambda () (string-match-p "^  ?▌K ⚙ " (agent-workspace-test-minimap--text project)))
               5)))))

(ert-deftest agent-workspace-minimap/a-looping-agent-s-lane ()
  "A looping agent's lane: ↻ after its role's icon, in its colour (dimmed
while it is, as its icon), what a loop does on hover, as on its bar; an
agent that doesn't loop, 2 blank columns there; every lane's │ in a
column, wide and narrow. L on a lane turns its loop on or off, its ↻
drawn or gone at once. A minimap too narrow for the words: the ↻ kept, 2
fewer minutes, the header's count its lanes'."
  (agent-workspace-test-minimap "looping"
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (ken (agent-workspace-create :role "builder" :name "ken"))
          (rex (agent-workspace-create :role "reviewer" :name "rex")))
      (setf (agent-workspace-agent-loop ada) t
            (agent-workspace-agent-loop rex) t)
      (agent-workspace--set-state rex 'asleep)
      (dolist (width '(80 33))
        (let ((lane (agent-workspace--minimap-lane ada width))
              (other (agent-workspace--minimap-lane ken width))
              (dim (agent-workspace--minimap-lane rex width)))
          (should (string-prefix-p " ▌A ⚙ ↻ " (substring-no-properties lane)))
          (should (string-prefix-p " ▌K ⚙   " (substring-no-properties other)))
          (should (string-prefix-p " ▌R ◎ ↻ " (substring-no-properties dim)))
          (dolist (each (list lane other dim))
            (should (<= (string-width each) width)))
          (should (equal (agent-workspace-test-minimap--bar lane) (agent-workspace-test-minimap--bar other)))
          (should (equal (agent-workspace-test-minimap--bar dim) (agent-workspace-test-minimap--bar other)))
          ;; In its colour, as its icon; on hover what its bar's ↻ says.
          (let ((at (string-search "↻" lane))
                (bar (agent-workspace-line ada 120)))
            (should (equal (get-text-property at 'face lane) (agent-workspace--fg ada)))
            (should (equal (get-text-property at 'face lane) (get-text-property 4 'face lane)))
            (should (equal (get-text-property at 'help-echo lane)
                           "It loops: once free, it takes the next ready issue (L)"))
            (should (equal (get-text-property at 'help-echo lane)
                           (get-text-property (string-search "↻" bar) 'help-echo bar)))
            (should (equal (get-text-property (1+ at) 'help-echo lane) (get-text-property at 'help-echo lane))))
          ;; rex asleep: its ↻ dimmed as its icon is.
          (let ((face (get-text-property (string-search "↻" dim) 'face dim)))
            (should (equal face (get-text-property (string-search "◎" dim) 'face dim)))
            (should-not (equal face (agent-workspace--fg rex))))))
      (agent-workspace-open t)
      (should (string-match-p "^  ?▌A ⚙ ↻ " (agent-workspace-test-minimap--text project)))
      ;; L on ken's lane: its ↻ drawn; on ada's: gone.
      (cl-letf (((symbol-function 'agent-workspace--loop-beads-p) #'always)
                ((symbol-function 'agent-workspace--loop-soon) #'ignore)
                ((symbol-function 'agent-workspace--loop-watch-update) #'ignore))
        (agent-workspace-test-minimap--goto project "▌K")
        (call-interactively #'agent-workspace-loop-here)
        (should (agent-workspace-agent-loop ken))
        (should (agent-workspace-test-wait-for
                 (lambda () (string-match-p "^  ?▌K ⚙ ↻ " (agent-workspace-test-minimap--text project)))
                 5))
        (agent-workspace-test-minimap--goto project "▌A")
        (call-interactively #'agent-workspace-loop-here)
        (should-not (agent-workspace-agent-loop ada))
        (should (agent-workspace-test-wait-for
                 (lambda () (string-match-p "^  ?▌A ⚙   " (agent-workspace-test-minimap--text project)))
                 5)))
      ;; Too narrow for the words (a 30-column issue list): the ↻ kept, 2
      ;; fewer minutes than the 6 columns before them left, as the header says.
      (let ((agent-workspace-issues-width 30))
        (agent-workspace-layout (agent-workspace--app project))
        (let* ((window (agent-workspace--minimap-window project))
               (width (agent-workspace--lanes-width window))
               (cells (agent-workspace--minimap-cells width)))
          (should-not (cdr cells))
          (should (= (car cells) (- width 6 5 2)))
          (with-selected-window window
            (should (string-match-p (format "\\` CREW  %d minutes *\\'" (car cells))
                                    (substring-no-properties (agent-workspace--minimap-header)))))
          (with-current-buffer (window-buffer window)
            (should (string-match-p (format " ▌K ⚙ ↻ %s │ ○ ?\n" (make-string (car cells) ?·)) (buffer-string)))
            (should (string-match-p (format " ▌A ⚙   %s │ ○ ?\n" (make-string (car cells) ?·))
                                    (buffer-string)))))))))

(ert-deftest agent-workspace-minimap/a-narrow-lane-without-its-words ()
  "A lane with fewer than `agent-workspace-minimap-words-width' columns
left for its words (12) drops them rather than cut them: its avatar, its
role's icon, its ↻ column, as many minutes as fit (an edit 18 minutes ago
among them), │ and its state's glyph at its end; the words on hover there,
its name and role on its avatar's. Every lane as many minutes, their │ in
a column. With 12 left, its words and 15 minutes, as at 80; with 11, none,
the longest strip, 27 minutes (doom-pbk.232)."
  (agent-workspace-test-minimap "narrow"
    (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
           (ken (agent-workspace-create :role "builder" :name "ken"))
           ;; A minute's start: its cells don't move on as the seconds go.
           (now (* 60 (ffloor (/ (float-time) 60)))))
      (cl-letf (((symbol-function 'float-time) (lambda (&rest _) now)))
        (agent-workspace-test-minimap--turn ada (- now 1500))
        (setq now (- now 1080))
        (agent-workspace-test-minimap--tool ada "edit" "src/a.el" 3)
        (setq now (+ now 1080))
        (agent-workspace-test-minimap--tool ada "read" "README" 1)
        (cl-flet ((text (agent width) (substring-no-properties (agent-workspace--minimap-lane agent width))))
          ;; Wide: 15 minutes, the edit out of them, its words.
          (should (equal (agent-workspace--minimap-cells 80) '(15 . 51)))
          (should (string-match-p (concat "\\` ▌A ⚙   " (make-string 14 ?·) "≡ │ ⚙  ?README:1\\'") (text ada 80)))
          (should (string-match-p (concat "\\` ▌K ⚙   " (make-string 15 ?·) " │ ○  ?at the desk\\'") (text ken 80)))
          ;; 33 columns (the crew under treemacs), 4 left for its words: none,
          ;; 20 minutes, the edit among them, its glyph at the lane's end.
          (should (equal (agent-workspace--minimap-cells 33) '(20)))
          (let ((lane (agent-workspace--minimap-lane ada 33))
                (quiet (agent-workspace--minimap-lane ken 33)))
            (should (string-match-p (concat "\\` ▌A ⚙   ·\\+" (make-string 17 ?·) "≡ │ ⚙ ?\\'") (substring-no-properties lane)))
            (should (string-match-p (concat "\\` ▌K ⚙   " (make-string 20 ?·) " │ ○ ?\\'") (substring-no-properties quiet)))
            (should (= (string-width lane) 33))
            (should (= (string-width quiet) 33))
            (should-not (string-search "README" lane))
            ;; Every lane's │ in a column.
            (should (equal (agent-workspace-test-minimap--bar lane) (list 29 '(space :align-to 29))))
            (should (equal (agent-workspace-test-minimap--bar quiet) (agent-workspace-test-minimap--bar lane)))
            ;; Its words on hover, its name and role on its avatar.
            (should (equal (get-text-property (string-search "│" lane) 'help-echo lane) "README:1"))
            (should (equal (get-text-property (1- (length (string-trim-right lane))) 'help-echo lane) "README:1"))
            (should (equal (get-text-property (string-search "○" quiet) 'help-echo quiet) "at the desk"))
            (should (equal (get-text-property 1 'help-echo lane) "ada · builder"))
            (should (eq (get-text-property 0 'agent-workspace-minimap-agent lane) ada)))
          ;; 12 left: its words; 11: none, 27 minutes, the most kept.
          (should (equal (agent-workspace--minimap-cells 41) '(15 . 12)))
          (should (string-suffix-p "│ ⚙  README:1" (text ada 41)))
          (should (equal (agent-workspace--minimap-cells 40) '(27)))
          (should (= (agent-workspace--activity-kept) 27))
          (should (string-match-p (concat "\\` ▌A ⚙   " (make-string 8 ?·) "\\+" (make-string 17 ?·) "≡ │ ⚙ ?\\'")
                                  (text ada 40)))
          ;; Fewer columns wanted for the words: them again at 37.
          (should (equal (agent-workspace--minimap-cells 37) '(24)))
          (let ((agent-workspace-minimap-words-width 6))
            (should (equal (agent-workspace--minimap-cells 37) '(15 . 8)))
            (should (string-suffix-p "│ ⚙  README:1" (text ada 37)))))))))

(ert-deftest agent-workspace-minimap/a-narrow-minimap-s-header ()
  "The minimap's header line: its lanes' minutes, and where now over their
words; too narrow for them (a 30-column issue list), the minutes its lanes
show instead, no where now (doom-pbk.232)."
  (agent-workspace-test-minimap "narrow-header"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-open t)
    (with-selected-window (agent-workspace--minimap-window project)
      (should (string-match-p "\\` CREW  15 minutes +where now \\'"
                              (substring-no-properties (agent-workspace--minimap-header)))))
    (let ((agent-workspace-issues-width 30))
      (agent-workspace-layout (agent-workspace--app project))
      (let* ((window (agent-workspace--minimap-window project))
             (cells (agent-workspace--minimap-cells (agent-workspace--lanes-width window))))
        (should-not (cdr cells))
        (with-selected-window window
          (should (string-match-p (format "\\` CREW  %d minutes *\\'" (car cells))
                                  (substring-no-properties (agent-workspace--minimap-header)))))
        (with-current-buffer (window-buffer window)
          (should (string-match-p (format " ▌A ⚙   %s │ ○ ?\n" (make-string (car cells) ?·)) (buffer-string))))))))

(ert-deftest agent-workspace-minimap/where-it-is-this-turn ()
  "After the bar, the file and line only while the agent works, and only
its turn's: each tool call's; its hand raised, what it asks. Done, then at
the desk: its state in words, dimmed, no file, its cells as they were;
napping, nothing to do, in no role's words; o opens the file it was last
in, at its line. A new turn before its first file: working, not the turn
before's file; its first file then \(doom-pbk.129)."
  (agent-workspace-test-minimap "where"
    (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
           ;; A minute's start: its cells don't move on as the seconds go.
           (now (* 60 (ffloor (/ (float-time) 60)))))
      (cl-letf (((symbol-function 'float-time) (lambda (&rest _) now))
                ((symbol-function 'agent-workspace--turn-branch) #'ignore)
                ((symbol-function 'agent-workspace--branch-sync) #'ignore))
        (cl-flet* ((lane () (agent-workspace--minimap-lane ada 80))
                   (cells () (substring-no-properties (lane) 0 (string-search "│" (lane))))
                   (later () (setq now (+ now 1)))
                   (dimmed (text)
                     (let ((lane (lane)))
                       (should (string-suffix-p text lane))
                       (should-not (string-search "src/a.el" lane))
                       (should (eq (get-text-property (1- (length lane)) 'face lane) 'shadow)))))
          ;; Its turn: working until its first file, then each tool call's.
          (agent-workspace-test-minimap--event ada 'input-submitted '((:prompt . "Build the lexer")))
          (should (eq (agent-workspace-agent-state ada) 'working))
          (dimmed "│ ⚙  working")
          (later)
          (agent-workspace-test-minimap--tool ada "read" "README" 1)
          (should (string-suffix-p "README:1" (lane)))
          (later)
          (agent-workspace-test-minimap--tool ada "edit" "src/a.el" 2)
          (should (string-suffix-p "src/a.el:2" (lane)))
          ;; Its hand raised: what it asks; answered: its file again.
          (agent-workspace-test-minimap--event ada 'permission-request '((:tool-call . ((:title . "npm install") (:kind . "execute")))))
          (should (string-suffix-p "wants to run npm install" (lane)))
          (agent-workspace-test-minimap--event ada 'permission-response)
          (should (string-suffix-p "src/a.el:2" (lane)))
          ;; Its turn over: done, then at the desk once looked at; no file.
          (let ((before (cells)))
            (later)
            (agent-workspace-test-minimap--event ada 'turn-complete '((:stop-reason . "end_turn")))
            (should (eq (agent-workspace-agent-state ada) 'done))
            (dimmed "done, have a look")
            (agent-workspace-seen ada)
            (should (eq (agent-workspace-agent-state ada) 'desk))
            (dimmed "at the desk")
            (should (equal (cells) before))
            ;; Napping: the same words whatever its role.
            (agent-workspace--set-state ada 'nap)
            (dimmed "napping: nothing to do")
            (agent-workspace--set-state ada 'desk))
          ;; o at rest: the file it was last in, at its line.
          (with-temp-buffer
            (insert (lane))
            (goto-char (point-min))
            (save-window-excursion
              (agent-workspace-minimap-open)
              (should (equal (buffer-file-name)
                             (expand-file-name "src/a.el" (agent-workspace-agent-worktree ada))))
              (should (= (line-number-at-pos) 2))
              (kill-buffer)))
          ;; A new turn, commands only: working, not the last turn's file.
          (later)
          (agent-workspace-test-minimap--event ada 'input-submitted '((:prompt . "Go on")))
          (later)
          (agent-workspace-test-minimap--tool ada "execute")
          (dimmed "working")
          ;; Its first file.
          (later)
          (agent-workspace-test-minimap--tool ada "read" "README" 3)
          (should (string-suffix-p "README:3" (lane))))))))

(ert-deftest agent-workspace-minimap/waiting-on-its-background-work ()
  "An agent waiting on its background work after its turn works: a >
each minute it waits (over its turn's read, as many: a command), not ·,
its lane drawn again as minutes pass; after the bar what it waits on,
dimmed: ⧖ 1 command. No longer waiting: those minutes kept, the next ·."
  (agent-workspace-test-minimap "waiting"
    (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
           ;; A minute's start: its cells don't move on as the seconds go.
           (now (* 60 (ffloor (/ (float-time) 60))))
           (minutes agent-workspace-activity-minutes))
      (cl-letf (((symbol-function 'float-time) (lambda (&rest _) now))
                ((symbol-function 'agent-workspace--turn-branch) #'ignore)
                ((symbol-function 'agent-workspace--branch-sync) #'ignore))
        (cl-flet* ((lane () (agent-workspace--minimap-lane ada 80))
                   (cells () (let* ((lane (substring-no-properties (lane)))
                                    (bar (string-search "│" lane)))
                               (substring lane (- bar 1 minutes) (1- bar)))))
          ;; Its turn: a read, then its command left running as it ends.
          (agent-workspace-test-minimap--turn ada)
          (agent-workspace-test-minimap--tool ada "read" "README" 1)
          (setq now (+ now 30))
          (agent-workspace--set-state ada 'done)
          (puthash ada (list :commands 1 :after 'done) agent-workspace--background)
          (agent-workspace--set-state ada 'waiting)
          (should (equal (cells) (concat (make-string (1- minutes) ?·) ">")))
          (setq now (+ now 180))
          (should (equal (cells) (concat (make-string (- minutes 4) ?·) ">>>>")))
          (should (agent-workspace--minimap-busy-p project))
          ;; What it waits on, dimmed.
          (let ((lane (lane)))
            (should (string-match-p "│ ⧖ +1 command\\'" (substring-no-properties lane)))
            (should (eq (get-text-property (1- (length lane)) 'face lane) 'shadow)))
          ;; Its command over: those minutes kept.
          (agent-workspace--background-forget ada)
          (agent-workspace--set-state ada 'done)
          (setq now (+ now 120))
          (should (equal (cells) (concat (make-string (- minutes 6) ?·) ">>>>··")))
          (should-not (string-search "command" (lane))))))))

(ert-deftest agent-workspace-minimap/each-agent-s-role ()
  "Each agent's role's icon right after its avatar, on its lane or its quiet
line: in its colour, dimmed while it is (not shadow); its name and role on
hover, avatar and icon. A project's role without an icon: ▶, its lane's │
where the others' are."
  (agent-workspace-test-minimap "roles"
    (make-directory (expand-file-name ".agent-workspace/roles" project) t)
    (write-region "---\ndescription: triages what comes in\n---\nTriage.\n" nil
                  (expand-file-name ".agent-workspace/roles/triager.md" project))
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (tess (agent-workspace-create :role "triager" :name "tess"))
          (rex (agent-workspace-create :role "reviewer" :name "rex")))
      (agent-workspace-test-minimap--tool ada "edit" "src/a.el" 1)
      (agent-workspace-test-minimap--tool tess "read" "README" 1)
      (agent-workspace--set-state rex 'asleep)
      (agent-workspace-open t)
      (let* ((lines (with-current-buffer (agent-workspace--minimap-buffer project)
                      (split-string (buffer-string) "\n")))
             (line (lambda (text) (seq-find (lambda (line) (string-search text line)) lines)))
             (ada-lane (funcall line "▌A"))
             (tess-lane (funcall line "▌T"))
             (quiet (funcall line "▌R")))
        (should (string-prefix-p " ▌A ⚙ " ada-lane))
        (should (string-prefix-p " ▌T ▶ " tess-lane))
        (should (string-match-p (concat "\\` ▌R ◎   " (make-string agent-workspace-activity-minutes ?·)
                                        " │ ⏻  ?asleep")
                                quiet))
        (should-not (string-search "rex" quiet))
        (should (equal (agent-workspace-test-minimap--bar quiet) (agent-workspace-test-minimap--bar ada-lane)))
        (should (equal (agent-workspace-test-minimap--bar tess-lane) (agent-workspace-test-minimap--bar ada-lane)))
        ;; ada's icon in its colour; its name and role on avatar and icon.
        (should (equal (get-text-property 4 'face ada-lane) (agent-workspace--fg ada)))
        (should (equal (get-text-property 1 'help-echo ada-lane) "ada · builder"))
        (should (equal (get-text-property 4 'help-echo ada-lane) "ada · builder"))
        (should (equal (get-text-property 4 'help-echo tess-lane) "tess · triager"))
        ;; rex asleep: its icon dimmed as its avatar is, not shadow.
        (let ((at (string-search "◎" quiet)))
          (should (equal (get-text-property at 'face quiet)
                         (list :foreground (agent-ui-blend (agent-ui-background)
                                                           (agent-ui-color (agent-workspace-agent-face rex)) 0.4))))
          (should (equal (get-text-property (string-search "▌R" quiet) 'help-echo quiet) "rex · reviewer"))
          (should (equal (get-text-property at 'help-echo quiet) "rex · reviewer")))))))

(ert-deftest agent-workspace-minimap/a-cell-what-it-did-most ()
  "A cell shows what its agent did most in its minute (its kinds' first), a
hand raised whatever else; in a terminal ≡ read, + edit, > run, ! asked,
· nothing."
  (let ((agent (agent-workspace--make-agent :name "ada" :role "builder" :colour "blue" :project "/p/"))
        (agent-workspace--minimap-measured (make-hash-table :test #'eq :weakness 'key)))
    (should (equal (mapcar (lambda (kinds) (agent-workspace--minimap-cell agent kinds))
                           '((read run) (run read) (edit run read) (read asked) nil))
                   '("≡" ">" "+" "!" "·")))
    (should (memq 'bold (get-text-property 0 'face (agent-workspace--minimap-cell agent '(edit)))))
    (should (memq 'warning (get-text-property 0 'face (agent-workspace--minimap-cell agent '(read asked)))))))

(defmacro agent-workspace-test-minimap--graphic (width &rest body)
  "BODY as in a graphical frame, a column 8 pixels, a nerd icon as wide as
WIDTH says (a function of its :height, 1.0 the text's); nerd-icons
standing in, an icon its name."
  (declare (indent 1))
  `(let ((agent-workspace--minimap-measured (make-hash-table :test #'eq :weakness 'key)))
     (cl-letf (((symbol-function 'display-graphic-p) #'always)
               ((symbol-function 'frame-char-width) (lambda (&rest _) 8))
               ((symbol-function 'agent-workspace--nerd) (lambda (name) (and name (concat "icon:" name))))
               ((symbol-function 'string-pixel-width)
                (lambda (text &rest _)
                  (let ((face (get-text-property 0 'face text)))
                    (if-let* ((height (and (consp face) (consp (car face)) (plist-get (car face) :height))))
                        (funcall ,width height)
                      (* 8 (string-width text)))))))
       ,@body)))

(ert-deftest agent-workspace-minimap/nerd-icons-a-column-wide ()
  "In a graphical frame a cell is its kind's nerd icon (a magnifying glass,
a pencil, a play, a hand), drawn as large as fits a column: 0.61 of the
text's height for an icon 13 pixels wide and a column of 8; in its cell's
faces too. None fitting at half the text's height, or no nerd icon (no
nerd-icons, or its font), its glyph."
  (let ((agent (agent-workspace--make-agent :name "ada" :role "builder" :colour "blue" :project "/p/"))
        (family (agent-workspace--nerd-family)))
    (agent-workspace-test-minimap--graphic (lambda (height) (round (* 13 height)))
      (should (equal (mapcar (lambda (kind) (agent-workspace--minimap-glyph kind)) '(read edit run asked none))
                     `(("icon:nf-md-magnify" :family ,family :height 0.61)
                       ("icon:nf-md-pencil" :family ,family :height 0.61)
                       ("icon:nf-md-play" :family ,family :height 0.61)
                       ("icon:nf-md-hand_back_right" :family ,family :height 0.61)
                       ("·"))))
      (let ((cell (agent-workspace--minimap-cell agent '(edit))))
        (should (equal cell "icon:nf-md-pencil"))
        (should (equal (car (get-text-property 0 'face cell)) `(:family ,family :height 0.61)))
        (should (memq 'bold (get-text-property 0 'face cell)))))
    ;; A pixel wider than its height says: 9 at 0.61, smaller until it fits.
    (agent-workspace-test-minimap--graphic (lambda (height) (if (= height 1.0) 13 (1+ (round (* 13 height)))))
      (let ((height (plist-get (cdr (agent-workspace--minimap-glyph 'read)) :height)))
        (should (< 0.5 height 0.61))
        (should (<= (1+ (round (* 13 height))) 8))))
    ;; Never a column wide down to half its height: its glyph.
    (agent-workspace-test-minimap--graphic (lambda (_) 40)
      (should (equal (agent-workspace--minimap-glyph 'read) '("≡"))))
    (agent-workspace-test-minimap--graphic (lambda (height) (round (* 13 height)))
      (cl-letf (((symbol-function 'agent-workspace--nerd) #'ignore))
        (should (equal (mapcar (lambda (kind) (car (agent-workspace--minimap-glyph kind))) '(read edit run asked))
                       '("≡" "+" ">" "!")))))))

(ert-deftest agent-workspace-minimap/a-cell-a-column ()
  "A cell's glyph drawn wider than a column (≡ from another font) is its
kind's next one, a column wide (=), in its cells; one drawn a column wide
kept. Measured once a frame, again when its font changes."
  (let ((agent (agent-workspace--make-agent :name "ada" :role "builder" :colour "blue" :project "/p/"))
        (measured 0))
    (let ((agent-workspace--minimap-measured (make-hash-table :test #'eq :weakness 'key)))
      (should (equal (agent-workspace--minimap-glyph 'read) '("≡")))
      (should (equal (agent-workspace--minimap-cell agent '(read edit)) "≡")))
    (let ((agent-workspace--minimap-measured (make-hash-table :test #'eq :weakness 'key)))
      (cl-letf* ((width (symbol-function 'string-pixel-width))
                 ((symbol-function 'string-pixel-width)
                  (lambda (text &rest args)
                    (cl-incf measured)
                    (+ (apply width text args) (* (frame-char-width) (cl-count ?≡ text))))))
        (should (equal (agent-workspace--minimap-cell agent '(read edit)) "="))
        (should (equal (mapcar (lambda (kind) (car (agent-workspace--minimap-glyph kind))) '(edit run asked none))
                       '("+" ">" "!" "·")))
        ;; Once a frame: not measured again.
        (setq measured 0)
        (agent-workspace--minimap-cell agent '(read))
        (should (= measured 0))
        ;; Another font: measured again.
        (cl-letf (((symbol-function 'face-font) (lambda (&rest _) "another font")))
          (should (equal (agent-workspace--minimap-glyph 'read) '("="))))
        (should (> measured 0))))))

(ert-deftest agent-workspace-minimap/a-lane-never-past-its-edge ()
  "A lane fitting its columns but drawn wider (glyphs from wider fonts) is
cut to its pixels, … at its end; its │ where every lane's is."
  (agent-workspace-test-minimap "edge"
    (let ((ada (agent-workspace-create :role "builder" :name "ada")))
      (agent-workspace-test-minimap--turn ada)
      (agent-workspace-test-minimap--tool ada "edit" "src/✎✎✎✎✎✎✎✎✎✎✎✎✎✎✎✎✎✎✎✎.el" 3)
      (agent-workspace-test-minimap--wide
        (let ((lane (agent-workspace--minimap-lane ada 50)))
          (should (<= (string-pixel-width lane) 50))
          (should (string-suffix-p "…" lane))
          (should (string-search "+" lane))
          (should (eq (get-text-property (1- (length lane)) 'agent-workspace-minimap-agent lane) ada))
          (should (equal (nth 1 (agent-workspace-test-minimap--bar lane)) `(space :align-to ,(+ 9 agent-workspace-activity-minutes)))))
        ;; Drawn: no line past the window's edge.
        (agent-workspace-open t)
        (let ((window (get-buffer-window (agent-workspace--minimap-buffer project))))
          (with-current-buffer (window-buffer window)
            (dolist (line (split-string (buffer-string) "\n"))
              (should (< (string-pixel-width line) (window-body-width window t))))))))))

(ert-deftest agent-workspace-minimap/drawn-as-they-do-things ()
  "Drawn again as an agent does things, a burst once, a quarter of a second
on; at the next minute while a lane has something, not while every lane is
dots; not while the app is left; no redraw waiting once it's closed."
  (agent-workspace-test-minimap "live"
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (draws 0))
      (agent-workspace-open t)
      (should (string-search "· │ ○  at the desk" (agent-workspace-test-minimap--text project)))
      ;; Every lane dots: no redraw at the next minute.
      (should-not (gethash project agent-workspace--minimap-timers))
      ;; At work: its turn's files shown.
      (agent-workspace-test-minimap--turn ada)
      (cl-letf* ((draw (symbol-function 'agent-workspace--minimap-draw))
                 ((symbol-function 'agent-workspace--minimap-draw)
                  (lambda (project) (cl-incf draws) (funcall draw project))))
        (dotimes (_ 5) (agent-workspace-test-minimap--tool ada "read" "README" 1))
        (should (= draws 0))
        (should (agent-workspace-test-wait-for (lambda () (string-search "README:1" (agent-workspace-test-minimap--text project))) 2))
        (should (= draws 1))
        ;; A redraw waits for the next minute (its cells move on).
        (should (timerp (gethash project agent-workspace--minimap-timers)))
        ;; Left: nothing drawn, nothing waiting for it.
        (with-current-buffer (agent-workspace--issues-buffer project)
          (agent-workspace-leave t))
        (agent-workspace-test-minimap--tool ada "edit" "src/a.el" 2)
        (agent-workspace-test-sleep 0.4)
        (should (= draws 1))
        (should (string-search "README:1" (agent-workspace-test-minimap--text project)))
        ;; Back: drawn as it is now (the frame's size again: a wait in batch
        ;; gives it the terminal's).
        (agent-workspace-test-frame-size 220 40)
        (agent-workspace-open t)
        (should (string-search "src/a.el:2" (agent-workspace-test-minimap--text project)))
        (agent-workspace--close-app project)
        (should-not (gethash project agent-workspace--minimap-timers))))))

(ert-deftest agent-workspace-minimap/role-files-checked-once-a-second ()
  "A draw checks the role files once, however many glyphs and words its
lanes take from roles; another within the second, not at all (doom-t52e:
each of them listed the role folders and read every file's time)."
  (agent-workspace-test-minimap "roles-once"
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (kim (agent-workspace-create :role "reviewer" :name "kim"))
          (checked 0))
      (agent-workspace-open t)
      (setf (agent-workspace-agent-state ada) 'working
            (agent-workspace-agent-state kim) 'nap)
      ;; Read a while ago.
      (maphash (lambda (_ entry) (setf (nth 3 entry) (- (float-time) 5))) agent-workspace--roles-cache)
      (cl-letf* ((role-files (symbol-function 'agent-workspace--role-files))
                 ((symbol-function 'agent-workspace--role-files)
                  (lambda (&rest args) (cl-incf checked) (apply role-files args))))
        (agent-workspace--minimap-draw project)
        (should (= checked 1))
        (agent-workspace--minimap-draw project)
        (should (= checked 1)))
      (should (string-search "☾  napping: nothing" (agent-workspace-test-minimap--text project))))))

(ert-deftest agent-workspace-minimap/scrolled-role-files-checked-once-a-second ()
  "Its lanes drawn again as they scroll (the wheel, n and p past the
edge) check the role files once a second at most, as every draw does
\(`agent-workspace--in-drawing-frame'); its agents' bars too, drawn
alone (doom-ijuj.6)."
  (agent-workspace-test-minimap "roles-scrolled"
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (kim (agent-workspace-create :role "reviewer" :name "kim"))
          (checked 0))
      (agent-workspace-open t)
      (setf (agent-workspace-agent-state ada) 'working
            (agent-workspace-agent-state kim) 'working)
      (maphash (lambda (_ entry) (setf (nth 3 entry) (- (float-time) 5))) agent-workspace--roles-cache)
      (cl-letf* ((role-files (symbol-function 'agent-workspace--role-files))
                 ((symbol-function 'agent-workspace--role-files)
                  (lambda (&rest args) (cl-incf checked) (apply role-files args))))
        (let ((window (agent-workspace--minimap-window project)))
          (agent-workspace--lanes-redraw window 1)
          (should (= checked 1))
          (agent-workspace--lanes-redraw window 0)
          (should (= checked 1)))
        ;; A second on, a bar drawn twice: checked once.
        (maphash (lambda (_ entry) (setf (nth 3 entry) (- (float-time) 5))) agent-workspace--roles-cache)
        (let ((bar (seq-find (lambda (window) (buffer-local-value 'agent-workspace--bar-of (window-buffer window)))
                             (window-list nil 'nomini))))
          (should bar)
          (agent-workspace--bar-draw bar)
          (agent-workspace--bar-draw bar))
        (should (= checked 2))))))

(ert-deftest agent-workspace-minimap/a-quiet-agent-s-line ()
  "Every agent on a line of its own, the quiet ones too: n/p reach each,
RET selects its agent, o says it's in no file yet (its agent, not \"No
agent on this line\"); five quiet agents in a 48-column minimap, all shown,
their lanes dots, nothing under them, none cut (doom-pbk.91,
doom-pbk.130)."
  (agent-workspace-test-minimap "quiet"
    (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
           (ken (agent-workspace-create :role "builder" :name "ken"))
           (liz (agent-workspace-create :role "builder" :name "liz")))
      (agent-workspace-test-minimap--tool ada "edit" "src/a.el" 1)
      (agent-workspace-open t)
      (agent-workspace-select ada)
      (agent-workspace-test-minimap--goto project "▌A")
      (agent-workspace-minimap-next)
      (should (eq (get-text-property (point) 'agent-workspace-minimap-agent) ken))
      (agent-workspace-minimap-next)
      (should (eq (get-text-property (point) 'agent-workspace-minimap-agent) liz))
      (agent-workspace-minimap-previous)
      (should (eq (get-text-property (point) 'agent-workspace-minimap-agent) ken))
      (should (equal (cadr (should-error (agent-workspace-minimap-open) :type 'user-error))
                     "ken is in no file yet"))
      (agent-workspace-minimap-select)
      (should (eq (agent-workspace--app-selected (agent-workspace--app project)) ken))))
  (agent-workspace-test-minimap "five-quiet"
    (pcase-dolist (`(,name ,role) '(("ada" "builder") ("ken" "builder") ("liz" "scribe")
                                    ("max" "reviewer") ("zoe" "investigator")))
      (agent-workspace-create :role role :name name))
    (let ((lines (agent-workspace-minimap-text project 48)))
      (should (= (length lines) 5))
      (dolist (line lines)
        (should-not (string-suffix-p "…" line)))
      (dolist (line (seq-take lines 5))
        (should (string-match-p (concat (make-string agent-workspace-activity-minutes ?·)
                                        " │ ○  ?at the desk\\'")
                                line))))))

(ert-deftest agent-workspace-minimap/its-keys ()
  "On a lane: j/k between lanes, RET selects its agent, o opens its file in
its worktree at its line. On a ⚠: d shows both agents' changes to its file."
  (agent-workspace-test-minimap "keys"
    (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
           (ken (agent-workspace-create :role "builder" :name "ken")))
      (write-region "(a ada)\n" nil (expand-file-name "src/a.el" (agent-workspace-agent-worktree ada)))
      (write-region "(a ken)\n(b)\n(c)\n" nil (expand-file-name "src/a.el" (agent-workspace-agent-worktree ken)))
      (agent-workspace-test-minimap--tool ada "edit" "src/a.el" 1)
      (agent-workspace-test-minimap--tool ken "read" "src/a.el" 3)
      (agent-workspace--activity-event ada '((:event . turn-complete)))
      (agent-workspace--activity-event ken '((:event . turn-complete)))
      ;; What they changed, worked out in the background.
      (should (agent-workspace-test-wait-for (lambda () (agent-workspace-conflicts project)) 10))
      (agent-workspace-open t)
      (agent-workspace-select ada)
      ;; j from ada's lane: ken's; RET selects ken.
      (agent-workspace-test-minimap--goto project "▌A")
      (agent-workspace-minimap-next)
      (should (eq (get-text-property (point) 'agent-workspace-minimap-agent) ken))
      (agent-workspace-minimap-select)
      (should (eq (agent-workspace--app-selected (agent-workspace--app project)) ken))
      ;; A key of the app's acts on the lane's agent.
      (agent-workspace-test-minimap--goto project "▌A")
      (should (eq (agent-workspace--current) ada))
      ;; o: ken's file, in its worktree, at its line.
      (agent-workspace-test-minimap--goto project "▌K")
      (save-window-excursion
        (agent-workspace-minimap-open)
        (should (equal (buffer-file-name)
                       (expand-file-name "src/a.el" (agent-workspace-agent-worktree ken))))
        (should (= (line-number-at-pos) 3))
        (kill-buffer))
      ;; d on the conflict: both diffs.
      (agent-workspace-open t)
      (agent-workspace-test-minimap--goto project "⚠")
      (save-window-excursion
        (agent-workspace-minimap-diff)
        (should (equal (buffer-name) "*ada + ken: src/a.el*"))
        (let ((text (buffer-string)))
          (should (string-search "# ada (agent/ada)" text))
          (should (string-search "+(a ada)" text))
          (should (string-search "# ken (agent/ken)" text))
          (should (string-search "+(a ken)" text)))
        (kill-buffer)))))

(provide 'agent-workspace-minimap-tests)

;;; agent-workspace-minimap-tests.el ends here
