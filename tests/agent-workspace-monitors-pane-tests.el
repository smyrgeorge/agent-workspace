;;; agent-workspace-monitors-pane-tests.el --- Tests for Agent workspace: the monitors' bar and pane  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-monitors-pane.el: the crew's monitors on its stage.
;; Their line (on and paused, not trusted and refused standing out, the
;; last firing and its outcome, the next), lined up with the agents'; their
;; bar last on the stage, after the pulse, in view when the bars are more
;; than fit, only with monitors, hidden by its option; their pane opened as
;; the pulse's (RET, TAB, a click), its tables (a Do and a Did whole,
;; wrapped; the short form elsewhere), drawn again as a monitor
;; changes; its keys (RET its file, x fires it, p pauses it, gr, ?), its
;; buttons (a row's by its status, its toolbar's, pressed with RET or a
;; click), the keys acting on an agent saying it isn't one, j/k reaching
;; it, M-] and M-[ skipping it.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defun agent-workspace-test-monitors-pane--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awmp/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (call-process "git" nil nil nil "init" "-q" "-b" "main")
      (write-region "hello\n" nil "README")
      (call-process "git" nil nil nil "add" "README")
      (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defun agent-workspace-test-monitors-pane--write (project name text)
  "PROJECT's monitor NAME's file, TEXT its form, trusted: its path."
  (let ((file (expand-file-name (concat ".agent-workspace/monitors/" name ".el") project)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert text))
    (agent-ui-dashboard-trust file)
    file))

(defconst agent-workspace-test-monitors-pane--unstick
  "(agent-workspace-monitor :when (:stalled 20) :do (:send \"Say why.\") :tries 3 :cooldown 15 :then (:tell-user))"
  "A monitor nudging a stalled agent.")

(defconst agent-workspace-test-monitors-pane--standup
  "(agent-workspace-monitor :when (:daily \"09:00\") :do (:send \"Standup: what are you on?\" :to \"ada\"))"
  "A monitor asking ada every morning.")

(defmacro agent-workspace-test-monitors-pane (name &rest body)
  "BODY in a new project NAME (`project'), a frame 160x40, the pulse and the
monitors' bar on, no app, crew or monitors before or after, nothing trusted
\(Agent UI's trust its own); its monitors unstick and standup written and
trusted, read as its first agent is made.  Agents' sessions plain buffers
\(no agent runs), at the desk; what's sent to them recorded (`sent', (NAME
. TEXT) each, the latest first); the minimap off, the room closed; bd not
run."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-monitors-pane--project ,name))
            (default-directory project)
            (trust (agent-workspace-test-tmp-file (format "awmp-trust/%s.eld" ,name)))
            (agent-ui-trust-file (progn (when (file-exists-p trust) (delete-file trust)) trust))
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--pulse-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--monitors-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--monitors (make-hash-table :test #'equal))
            (agent-workspace--monitors-paused (make-hash-table :test #'equal))
            (agent-workspace--monitors-said (make-hash-table :test #'equal))
            (agent-workspace--monitor-hands (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--stalls-progress (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--logs (make-hash-table :test #'equal))
            (agent-workspace-pulse t)
            (agent-workspace-monitors-bar t)
            (agent-workspace-minimap nil)
            (sent nil))
       (ignore sent)
       (agent-workspace-test-monitors-pane--write project "unstick" agent-workspace-test-monitors-pane--unstick)
       (agent-workspace-test-monitors-pane--write project "standup" agent-workspace-test-monitors-pane--standup)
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
                 ((symbol-function 'agent-workspace-send)
                  (lambda (agent text &rest _)
                    (push (cons (agent-workspace-agent-name agent) text) sent)
                    'sent)))
         (unwind-protect (progn ,@body)
           (dolist (project (hash-table-keys agent-workspace--apps))
             (agent-workspace--close-app project))
           (agent-workspace-close-all)
           (agent-workspace--monitors-stop project)
           (set-frame-parameter nil 'agent-workspace nil))))))

(defun agent-workspace-test-monitors-pane--crew (&rest specs)
  "Agents made from SPECS ((NAME ROLE)...): the agents."
  (mapcar (lambda (spec) (agent-workspace-create :role (cadr spec) :name (car spec)))
          specs))

(defun agent-workspace-test-monitors-pane--stage ()
  "The stage's windows, top down: their buffers' names (the issue list's
left out)."
  (mapcar (lambda (window) (buffer-name (window-buffer window)))
          (seq-remove (lambda (window) (window-parameter window 'window-side))
                      (window-list nil 'nomini (frame-first-window)))))

(defun agent-workspace-test-monitors-pane--time (string)
  "STRING, \"2026-12-18 10:00\" (here), as a `float-time'."
  (float-time (date-to-time (concat string ":00"))))

(defun agent-workspace-test-monitors-pane--figures (&rest keys)
  "The monitors' figures, KEYS over none on, at 10:00 on 2026-12-18."
  (append keys (list :on 0 :off 0 :paused 0 :untrusted 0 :refused 0
                     :now (agent-workspace-test-monitors-pane--time "2026-12-18 10:00"))))

(defun agent-workspace-test-monitors-pane--cell (text name key column)
  "The cell COLUMN of NAME's row in TEXT's table: its lines, joined by spaces.
None after a line ending with ⏎ (a line of its text): Agent UI wraps
there too.  KEY and COLUMN are fields of a line split at its │ (1: the
first after the box's border); its row, from the line whose field KEY is
NAME to the next naming one, those under it blank there.  Nil if no row
names it."
  (let ((pieces nil) (state 'before))
    (dolist (line (split-string text "\n"))
      (let* ((fields (split-string line "│"))
             (key-field (and (> (length fields) column) (string-trim (nth key fields))))
             (piece (and key-field (string-trim (nth column fields)))))
        (pcase state
          ('before (when (equal key-field name)
                     (setq state 'in)
                     (push piece pieces)))
          ('in (cond ((not (equal key-field "")) (setq state 'after))
                     ((not (string-empty-p piece)) (push piece pieces)))))))
    (and pieces (string-replace "⏎ " "⏎" (string-join (nreverse pieces) " ")))))

(defun agent-workspace-test-monitors-pane--whole (text)
  "TEXT without its spaces: a cell's text, wherever its lines broke.
Agent UI breaks a cell's lines at spaces, and a word longer than its
column (\"command.⏎Tell\", a line break shown as ⏎) wherever the column
ends: \"command.⏎T\" in a column 10 wide.  How wide each column is
depends on the others' cells, a next firing's time among them (\"09:00\"
before then, \"Sun 09:00\" after)."
  (and text (replace-regexp-in-string " " "" text)))

(defun agent-workspace-test-monitors-pane--whole-cell (text name key column)
  "A cell of TEXT's table, its spaces left out, wherever its lines broke.
NAME, KEY and COLUMN as `agent-workspace-test-monitors-pane--cell' takes
them; see `agent-workspace-test-monitors-pane--whole'."
  (agent-workspace-test-monitors-pane--whole (agent-workspace-test-monitors-pane--cell text name key column)))

(defun agent-workspace-test-monitors-pane--row-lines (text name)
  "How many lines the row of NAME takes in TEXT's first table naming it.
From the line whose first field (after the box's border) is NAME, then
each under it blank there, to the next naming one or its border."
  (let ((count 0) (state 'before))
    (dolist (line (split-string text "\n"))
      (let ((first (when-let* ((field (nth 1 (split-string line "│")))) (string-trim field))))
        (pcase state
          ('before (when (equal first name) (setq state 'in count 1)))
          ('in (if (equal first "") (cl-incf count) (setq state 'after))))))
    count))

(defun agent-workspace-test-monitors-pane--on (buffer key)
  "KEY typed in BUFFER, its window selected: its command run."
  (select-window (get-buffer-window buffer))
  (with-current-buffer buffer
    (call-interactively (key-binding (kbd key)))))

;; ====== ITS LINE ======

(ert-deftest agent-workspace-monitors-pane/its-line ()
  "Folded, ▸, its icon and name, the monitors on and paused, those not
trusted or refused only if any; on its right the last firing and its
outcome, then the next, both if they fit, else the last firing cut to
fit.  One with no agent to watch: what it did."
  (let* ((at (agent-workspace-test-monitors-pane--time "2026-12-18 10:00"))
         (moved (cons "unstick" (list :time (- at 600) :agent "linus" :outcome 'moved)))
         (next (cons "standup" (agent-workspace-test-monitors-pane--time "2026-12-18 11:30")))
         (line (lambda (figures width &optional open)
                 (substring-no-properties (agent-workspace--monitors-line figures width open (not open))))))
    (should (string-match-p
             "\\`▸ ◎  monitors · 3 on · 1 paused +unstick fired 10m ago: linus moved · next: standup 11:30 *\\'"
             (funcall line (agent-workspace-test-monitors-pane--figures :on 3 :paused 1 :last moved :next next) 120)))
    ;; Open: ▾, the pane's header line.
    (should (string-prefix-p "▾ ◎  monitors · 0 on"
                             (funcall line (agent-workspace-test-monitors-pane--figures) 120 t)))
    ;; Narrower: the last firing alone, then cut.
    (should (string-suffix-p "monitors · 3 on unstick fired 10m ago: linus moved"
                             (replace-regexp-in-string
                              " +" " " (string-trim-right
                                        (funcall line (agent-workspace-test-monitors-pane--figures
                                                       :on 3 :last moved :next next)
                                                 70))
                              nil nil nil 0)))
    (let ((cut (string-trim-right (funcall line (agent-workspace-test-monitors-pane--figures :on 3 :last moved) 56))))
      (should (string-match-p "\\`▸ ◎  monitors · 3 on +unstick fired .*…\\'" cut))
      (should (<= (string-width cut) 56)))
    ;; Not trusted and refused, standing out; no firing yet, the next alone.
    (let ((text (agent-workspace--monitors-line
                 (agent-workspace-test-monitors-pane--figures :on 1 :untrusted 1 :refused 2 :next next) 120)))
      (should (string-match-p "monitors · 1 on · 1 not trusted · 2 refused +next: standup 11:30 *\\'"
                              (substring-no-properties text)))
      (should (memq 'warning (ensure-list (get-text-property (string-search "1 not" text) 'face text))))
      (should (memq 'error (ensure-list (get-text-property (string-search "2 refused" text) 'face text)))))
    ;; Done, no agent to watch: what it did; failed: why.
    (should (string-suffix-p "nightly fired 2h ago: started review-12"
                             (string-trim-right
                              (funcall line (agent-workspace-test-monitors-pane--figures
                                             :on 1 :last (cons "nightly" (list :time (- at 7200) :outcome 'done
                                                                               :did "started review-12")))
                                       120))))
    (should (string-suffix-p "nightly fired 2h ago: failed: no workflow"
                             (string-trim-right
                              (funcall line (agent-workspace-test-monitors-pane--figures
                                             :on 1 :last (cons "nightly" (list :time (- at 7200) :outcome 'failed
                                                                               :error "no workflow")))
                                       120))))))

(ert-deftest agent-workspace-monitors-pane/drawn-again-as-its-times-change ()
  "Drawn again as a monitor's last firing's \"ago\" changes, as it says it:
by the minute under an hour, by the hour under a day, then by the day;
the recent firings' times of day never; no firing, no timer."
  (should (= (agent-workspace--monitors-ago-next 10) 20))
  (should (= (agent-workspace--monitors-ago-next 600) 30))
  (should (= (agent-workspace--monitors-ago-next 7200) 3570))
  (should (= (agent-workspace--monitors-ago-next (* 3 86400)) 86370))
  (let ((now 100000.0))
    (should (= (agent-workspace--monitors-next-tick
                (list :now now :monitors (list (list :last (list :time (- now 7200)))
                                               (list :pending (list (list :time (- now 900)) (list :time (- now 10))))
                                               (list :last nil))
                      :firings (list (cons "old" (list :time (- now 5))))))
               20))
    (should-not (agent-workspace--monitors-next-tick (list :now now :monitors (list (list :last nil)))))))

(ert-deftest agent-workspace-monitors-pane/its-bar-lined-up-with-the-agents ()
  "Its name in the agents' names' column: its icon two columns, where an
agent's avatar is, a blank, then monitors; with a favourite in the crew,
two blanks more, as the agents' names have."
  (let* ((ada (agent-workspace--make-agent :name "ada" :role "builder" :colour "blue" :state 'desk :project "/x/"))
         (agent (substring-no-properties (agent-workspace-line ada 120 nil t)))
         (column (lambda (gutter)
                   (let ((line (substring-no-properties
                                (agent-workspace--monitors-line (agent-workspace-test-monitors-pane--figures)
                                                                120 nil t gutter))))
                     (string-width (substring line 0 (string-search "monitors" line)))))))
    (should (= (funcall column nil) (string-width (substring agent 0 (string-search "ada" agent)))))
    (should (= (funcall column t) (+ 2 (funcall column nil))))))

;; ====== ON THE STAGE ======

(ert-deftest agent-workspace-monitors-pane/last-on-the-stage ()
  "Its bar after the pulse's, last, the hint below it when every pane is
folded; more agents than fit, those past the rows left out, the pulse and
the monitors in view.  Only with monitors: their files gone, no bar.
agent-workspace-monitors-bar nil: no bar."
  (let ((agents (mapcar (lambda (name) (agent-workspace--make-agent :name name :role "builder" :state 'desk
                                                                    :project "/nowhere/"))
                        '("a" "b" "c" "d"))))
    (cl-letf (((symbol-function 'agent-workspace--pulse-on-p) #'always)
              ((symbol-function 'agent-workspace--monitors-on-p) #'always))
      (should (equal (agent-workspace--stack-entries agents 3) (list (nth 0 agents) :pulse :monitors)))
      (should (equal (agent-workspace--stack-entries agents 9) (append agents '(:pulse :monitors)))))
    (cl-letf (((symbol-function 'agent-workspace--pulse-on-p) #'ignore)
              ((symbol-function 'agent-workspace--monitors-on-p) #'always))
      (should (equal (agent-workspace--stack-entries agents 3) (list (nth 0 agents) (nth 1 agents) :monitors))))
    (cl-letf (((symbol-function 'agent-workspace--pulse-on-p) #'ignore)
              ((symbol-function 'agent-workspace--monitors-on-p) #'ignore))
      (should (equal (agent-workspace--stack-entries agents 3) agents))))
  (agent-workspace-test-monitors-pane "stage"
    (pcase-let ((`(,ada ,_ken) (agent-workspace-test-monitors-pane--crew '("ada" "builder") '("ken" "builder"))))
      (let ((app (agent-workspace-open t))
            (bar " *bar · monitors · stage*"))
        (should (equal (agent-workspace-test-monitors-pane--stage)
                       (list "ada · builder" " *bar · ken · stage*" " *bar · pulse · stage*" bar)))
        (should (equal (window-total-height (get-buffer-window bar)) 1))
        (should (string-prefix-p "▸ ◎  monitors · 2 on" (with-current-buffer bar (buffer-string))))
        (should (equal (get-text-property 6 'help-echo (with-current-buffer bar (buffer-string)))
                       agent-workspace--monitors-help))
        ;; Every pane folded: the hint below it.
        (with-current-buffer (agent-workspace-agent-buffer ada) (agent-workspace-toggle))
        (should (equal (agent-workspace-test-monitors-pane--stage)
                       (list " *bar · ada · stage*" " *bar · ken · stage*" " *bar · pulse · stage*" bar
                             "*stage · stage*")))
        ;; The pulse off: right after the agents.
        (setopt agent-workspace-pulse nil)
        (should (equal (agent-workspace-test-monitors-pane--stage)
                       (list " *bar · ada · stage*" " *bar · ken · stage*" bar "*stage · stage*")))
        (setopt agent-workspace-pulse t)
        ;; Off: none.
        (setopt agent-workspace-monitors-bar nil)
        (should (equal (agent-workspace-test-monitors-pane--stage)
                       (list " *bar · ada · stage*" " *bar · ken · stage*" " *bar · pulse · stage*"
                             "*stage · stage*")))
        (setopt agent-workspace-monitors-bar t)
        (should (member bar (agent-workspace-test-monitors-pane--stage)))
        ;; 12 agents in a frame 10 rows high: the pulse and the monitors in
        ;; its last two rows.
        (agent-workspace-test-frame-size 160 11)
        (agent-workspace-layout app)
        (agent-workspace-test-monitors-pane--crew
         '("b1" "builder") '("b2" "builder") '("r1" "reviewer") '("r2" "reviewer") '("t1" "tester")
         '("t2" "tester") '("i1" "investigator") '("i2" "investigator") '("d1" "documenter") '("p1" "planner"))
        (agent-workspace-layout app)
        (let ((stage (agent-workspace-test-monitors-pane--stage)))
          (should (equal (last stage 2) (list " *bar · pulse · stage*" bar)))
          (should (= (length stage) (window-total-height (frame-root-window)))))
        ;; Their files gone (read again, as their folder's watch would):
        ;; the stage laid out again, no bar.
        (agent-workspace-test-frame-size 160 40)
        (delete-directory (expand-file-name ".agent-workspace/monitors/" project) t)
        (agent-workspace--monitors-read project)
        (agent-workspace-test-due-timers)
        (should-not (member bar (agent-workspace-test-monitors-pane--stage)))
        (should (member " *bar · pulse · stage*" (agent-workspace-test-monitors-pane--stage)))))))

(ert-deftest agent-workspace-monitors-pane/opened-as-the-pulse-s ()
  "RET, TAB or a click on its bar: its pane opens in place, the bars above
it, its line its header line, the cursor in it; TAB there folds it.  An
agent selected or the pulse opened, it folds.  j on the pulse's bar
reaches it, j on it the first agent, k on the first agent it; M-] and
M-[ skip it."
  (agent-workspace-test-monitors-pane "open"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-monitors-pane--crew '("ada" "builder") '("ken" "builder"))))
      (let* ((app (agent-workspace-open t))
             (bar " *bar · monitors · open*")
             (pane "*monitors · open*")
             (pulse " *bar · pulse · open*"))
        (agent-workspace-test-monitors-pane--on bar "RET")
        (should (equal (agent-workspace-test-monitors-pane--stage)
                       (list " *bar · ada · open*" " *bar · ken · open*" pulse pane)))
        (should (eq (window-buffer) (get-buffer pane)))
        (should (equal (window-parameter (selected-window) 'header-line-format)
                       '(:eval (agent-workspace--monitors-header-line))))
        (should (string-prefix-p "▾ ◎  monitors · 2 on" (substring-no-properties (agent-workspace--monitors-header-line))))
        (should-not (agent-workspace--app-open app))
        (should (eq (agent-workspace--stage-open app) :monitors))
        ;; Its pane: Agent UI's components.
        (with-current-buffer pane
          (dolist (part '("╭─ Monitors · 2 · 2 on" "stalled 20m" "daily at 09:00" "send to ada:"
                          "╭─ Recent firings" "None yet"))
            (should (string-search part (buffer-string)))))
        ;; TAB there: folded, the cursor on its bar.
        (agent-workspace-test-monitors-pane--on pane "TAB")
        (should (equal (agent-workspace-test-monitors-pane--stage)
                       (list " *bar · ada · open*" " *bar · ken · open*" pulse bar "*stage · open*")))
        (should (eq (window-buffer) (get-buffer bar)))
        ;; TAB on its bar: open; an agent selected, folded; a click: open.
        (agent-workspace-test-monitors-pane--on bar "TAB")
        (should (eq (window-buffer) (get-buffer pane)))
        (agent-workspace-select ada t)
        (should (equal (agent-workspace-test-monitors-pane--stage) (list "ada · builder" " *bar · ken · open*" pulse bar)))
        (agent-workspace-line-click (list 'mouse-1 (list (get-buffer-window bar) 3 '(0 . 0) 0)))
        (should (eq (window-buffer) (get-buffer pane)))
        ;; The pulse opened: the monitors folded, and the other way round.
        (agent-workspace-test-monitors-pane--on pulse "RET")
        (should (equal (agent-workspace-test-monitors-pane--stage)
                       (list " *bar · ada · open*" " *bar · ken · open*" "*pulse · open*" bar)))
        (agent-workspace-test-monitors-pane--on bar "RET")
        (should (equal (agent-workspace-test-monitors-pane--stage)
                       (list " *bar · ada · open*" " *bar · ken · open*" pulse pane)))
        ;; j/k on the bars: the pulse, then the monitors, then the first agent.
        (agent-workspace-test-monitors-pane--on pane "TAB")
        (agent-workspace-test-monitors-pane--on pulse "j")
        (should (eq (window-buffer) (get-buffer pane)))
        (agent-workspace-test-monitors-pane--on pane "TAB")
        (agent-workspace-test-monitors-pane--on bar "j")
        (should (eq (window-buffer) (agent-workspace-agent-buffer ada)))
        (agent-workspace-select ken)
        (agent-workspace-test-monitors-pane--on " *bar · ada · open*" "k")
        (should (eq (window-buffer) (get-buffer pane)))
        (agent-workspace-test-monitors-pane--on pane "TAB")
        (agent-workspace-test-monitors-pane--on bar "k")
        (should (eq (window-buffer) (get-buffer "*pulse · open*")))
        ;; M-] and M-[: agents only.
        (agent-workspace-select ken t)
        (call-interactively (cl-letf (((symbol-function 'display-graphic-p) #'always))
                              (key-binding (kbd "M-]"))))
        (should (eq (window-buffer) (agent-workspace-agent-buffer ada)))
        (call-interactively (cl-letf (((symbol-function 'display-graphic-p) #'always))
                              (key-binding (kbd "M-["))))
        (should (eq (window-buffer) (agent-workspace-agent-buffer ken)))))))

(ert-deftest agent-workspace-monitors-pane/its-pane-killed-folds-it ()
  "Its pane killed (C-x k, any `kill-buffer'): folded as TAB folds it,
the cursor on its bar; RET there opens it again, drawn anew."
  (agent-workspace-test-monitors-pane "killed"
    (agent-workspace-test-monitors-pane--crew '("ada" "builder"))
    (let ((app (agent-workspace-open t))
          (bar " *bar · monitors · killed*")
          (pane "*monitors · killed*"))
      (agent-workspace-test-monitors-pane--on bar "RET")
      (let ((buffer (get-buffer pane)))
        (should (eq (window-buffer) buffer))
        (with-current-buffer buffer (kill-current-buffer))
        (agent-workspace-test-due-timers)
        (should-not (buffer-live-p buffer)))
      (should-not (agent-workspace--monitors-open-p app))
      (should (eq (window-buffer) (get-buffer bar)))
      (agent-workspace-test-monitors-pane--on bar "RET")
      (should (eq (window-buffer) (get-buffer pane)))
      (with-current-buffer pane
        (should (string-search "Monitors · 2" (buffer-string)))))))

;; ====== ITS KEYS ======

(ert-deftest agent-workspace-monitors-pane/its-keys ()
  "In its pane, on a monitor's row: RET opens its file, x fires it (said
on its bar and in its pane's firings as it is: watching the agent it was
sent to), p pauses it and again resumes it; x on one paused says so; off
a row, the monitor picked.  gr reads their files again.  ? lists them."
  (agent-workspace-test-monitors-pane "keys"
    (agent-workspace-test-monitors-pane--crew '("ada" "builder"))
    (agent-workspace-open t)
    (let ((bar " *bar · monitors · keys*")
          (pane "*monitors · keys*")
          (popped nil))
      (agent-workspace-test-monitors-pane--on bar "RET")
      (cl-flet ((row (name)
                  (with-current-buffer pane
                    (goto-char (point-min))
                    (search-forward (concat " " name " "))
                    (set-window-point (get-buffer-window pane) (point))))
                (text (buffer) (with-current-buffer buffer (substring-no-properties (buffer-string))))
                ;; Its line, the pane's header line while it's open.
                (line () (with-selected-window (get-buffer-window pane)
                           (substring-no-properties (agent-workspace--monitors-header-line)))))
        ;; RET: its file.
        (row "standup")
        (cl-letf (((symbol-function 'pop-to-buffer) (lambda (buffer &rest _) (setq popped buffer))))
          (agent-workspace-test-monitors-pane--on pane "RET"))
        (should (equal (buffer-file-name popped)
                       (expand-file-name ".agent-workspace/monitors/standup.el" project)))
        (kill-buffer popped)
        ;; x: fired, sent to ada; its bar and pane drawn again.
        (row "standup")
        (agent-workspace-test-monitors-pane--on pane "x")
        (should (equal sent '(("ada" . "Standup: what are you on?"))))
        (agent-workspace-test-due-timers)
        (should (string-match-p "standup fired <1m ago: watching ada" (line)))
        (should (string-match-p "Recent firings · the last 1" (text pane)))
        (should (string-match-p "│ standup +│ ▌A ada +│ by you: sent ada: Standup: what are you on\\? +│ watching ada"
                                (text pane)))
        ;; p: paused; again, resumed.
        (row "standup")
        (agent-workspace-test-monitors-pane--on pane "p")
        (agent-workspace-test-due-timers)
        (should (string-match-p "monitors · 1 on · 1 paused" (line)))
        (should (string-match-p "│ +standup +│ paused +│" (text pane)))
        (row "standup")
        (should (string-match-p "is paused"
                                (cadr (should-error (agent-workspace-test-monitors-pane--on pane "x")
                                                    :type 'user-error))))
        (agent-workspace-test-monitors-pane--on pane "p")
        (agent-workspace-test-due-timers)
        (should (string-match-p "monitors · 2 on" (line)))
        ;; Off a row: picked.
        (with-current-buffer pane (goto-char (point-min)))
        (set-window-point (get-buffer-window pane) 1)
        (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "standup")))
          (agent-workspace-test-monitors-pane--on pane "x"))
        (should (= (length sent) 2))
        ;; gr: a new file read.
        (agent-workspace-test-monitors-pane--write
         project "queue" "(agent-workspace-monitor :when (:every 60) :do (:send \"Check the queue.\" :to \"ada\"))")
        (agent-workspace-test-monitors-pane--on pane "gr")
        (agent-workspace-test-due-timers)
        (should (string-match-p "│ +queue +│ on +│ ⏵ Pause +│ every 1h +│" (text pane)))
        (should (string-match-p "monitors · 3 on" (line)))
        ;; Folded: its bar says the same.
        (agent-workspace-test-monitors-pane--on pane "TAB")
        (should (string-match-p "monitors · 3 on .*standup fired <1m ago: watching ada" (text bar)))
        ;; ?: its keys.
        (let ((here (cdr (assoc "Here" (agent-workspace--help-groups agent-workspace-monitors-mode-map)))))
          (dolist (row '(("RET" "the monitor's file") ("x" "fire it now") ("p" "pause / resume it")
                         ("gr" "read them again") ("TAB" "open / fold")))
            (should (seq-some (lambda (entry) (and (equal (caar (car entry)) (car row))
                                                   (equal (cadr entry) (cadr row))))
                              here))))))))

(ert-deftest agent-workspace-monitors-pane/each-row-s-buttons ()
  "A monitor's row has its buttons beside its status: Pause, Fire and
Open on one on; Resume and Open on one paused; Open alone on one off,
not trusted or refused.  Each its verb and its monitor, for the pane;
its label its monitor's, for its keys.  Its toolbar: Pause all while one
is on, Resume all while one is paused, Reload always."
  (cl-flet ((buttons (status)
              (mapcar (lambda (button) (list (plist-get button :button) (plist-get button :prompt)))
                      (agent-workspace--monitors-buttons (list :name "unstick" :status status))))
            (toolbar (&rest counts)
              (mapcar (lambda (action) (plist-get action :label))
                      (plist-get (agent-workspace--monitors-toolbar counts) :actions))))
    (should (equal (buttons 'on) '(("Pause" "pause unstick") ("Fire" "fire unstick") ("Open" "open unstick"))))
    (should (equal (buttons 'paused) '(("Resume" "resume unstick") ("Open" "open unstick"))))
    (dolist (status '(off untrusted refused))
      (should (equal (buttons status) '(("Open" "open unstick")))))
    (should (equal (get-text-property 0 'agent-workspace-monitor (caar (buttons 'on))) "unstick"))
    (should (equal (toolbar :on 2 :paused 1) '("Pause all" "Resume all" "Reload")))
    (should (equal (toolbar :on 2 :paused 0) '("Pause all" "Reload")))
    (should (equal (toolbar :on 0 :paused 1) '("Resume all" "Reload")))
    (should (equal (toolbar :on 0 :paused 0 :untrusted 1 :refused 1) '("Reload"))))
  ;; Drawn: each row's beside its status.
  (let* ((figures (agent-workspace-test-monitors-pane--figures
                   :on 1 :paused 1 :off 1 :refused 1
                   :monitors (list (list :name "unstick" :status 'on :when-text "stalled 20m" :do-text "send: Say why.")
                                   (list :name "standup" :status 'paused :when-text "daily at 09:00"
                                         :do-text "send to ada: Standup")
                                   (list :name "restart" :status 'off :when-text "idle 10m"
                                         :do-text "start it again, fresh")
                                   (list :name "wrong" :status 'refused :why "its :when is (:soon)"))))
         (text (substring-no-properties
                (agent-ui-render (agent-workspace--monitors-table-box figures) (list :width 160 :graphic nil)))))
    (should (equal (agent-workspace-test-monitors-pane--cell text "unstick" 1 3) "⏵ Pause  ⏵ Fire  ⏵ Open"))
    (should (equal (agent-workspace-test-monitors-pane--cell text "standup" 1 3) "⏵ Resume  ⏵ Open"))
    (should (equal (agent-workspace-test-monitors-pane--cell text "restart" 1 3) "⏵ Open"))
    (should (equal (agent-workspace-test-monitors-pane--cell text "wrong" 1 3) "⏵ Open"))
    (should (equal (agent-workspace-test-monitors-pane--cell text "standup" 1 4) "daily at 09:00"))))

(ert-deftest agent-workspace-monitors-pane/its-buttons-pressed ()
  "Its buttons, pressed with RET or a click, run the pane's commands, no
prompt put anywhere: a row's Pause pauses its monitor, its row then
paused with Resume, which resumes it; Fire fires it, Open opens its
file.  Its toolbar's Pause all pauses every one on, Resume all resumes
them, the pane, its header line and its bar drawn again once for all;
Reload reads their files again.  Hovered, each says what it does."
  (agent-workspace-test-monitors-pane "buttons"
    (agent-workspace-test-monitors-pane--crew '("ada" "builder"))
    (agent-workspace-open t)
    (let ((bar " *bar · monitors · buttons*")
          (pane "*monitors · buttons*")
          (popped nil)
          (redraws 0))
      (agent-workspace-test-monitors-pane--on bar "RET")
      (cl-labels ((text () (with-current-buffer pane (substring-no-properties (buffer-string))))
                  (line () (with-selected-window (get-buffer-window pane)
                             (substring-no-properties (agent-workspace--monitors-header-line))))
                  (toolbar () (car (split-string (string-trim (text)) "\n")))
                  (buttons (name) (agent-workspace-test-monitors-pane--whole-cell (text) name 1 3))
                  ;; LABEL's button: on NAME's row, else the toolbar's.
                  (at (label &optional name)
                    (with-current-buffer pane
                      (goto-char (point-min))
                      (when name
                        (search-forward (concat " " name " ")))
                      (search-forward (concat "⏵ " label))
                      (- (point) (length label))))
                  ;; RET on it, the cursor there.
                  (press (label &optional name)
                    (set-window-point (get-buffer-window pane) (at label name))
                    (agent-workspace-test-monitors-pane--on pane "RET")
                    (agent-workspace-test-due-timers))
                  ;; A click on it, the cursor elsewhere.
                  (click (label &optional name)
                    (let* ((pos (at label name))
                           (command (lookup-key (get-text-property pos 'keymap (get-buffer pane)) [mouse-1])))
                      (set-window-point (get-buffer-window pane) 1)
                      (funcall command (list 'mouse-1 (list (get-buffer-window pane) pos '(0 . 0) 0)))
                      (agent-workspace-test-due-timers))))
        (should (equal (toolbar) "⏵ Pause all   ⏵ Reload"))
        (should (equal (buttons "standup") "⏵Pause⏵Fire⏵Open"))
        (with-current-buffer pane
          (should (equal (get-text-property (at "Pause" "standup") 'help-echo)
                         "RET: pause it: it fires nothing until resumed (p)"))
          (should (equal (get-text-property (at "Pause all") 'help-echo) "RET: pause every monitor that's on")))
        ;; A row's Pause, then its Resume.
        (press "Pause" "standup")
        (should (string-match-p "monitors · 1 on · 1 paused" (line)))
        (should (equal (agent-workspace-test-monitors-pane--cell (text) "standup" 1 2) "paused"))
        (should (equal (buttons "standup") "⏵Resume⏵Open"))
        (should (equal (toolbar) "⏵ Pause all   ⏵ Resume all   ⏵ Reload"))
        (click "Resume" "standup")
        (should (string-match-p "monitors · 2 on" (line)))
        (should (equal (buttons "standup") "⏵Pause⏵Fire⏵Open"))
        ;; Fire, Open.
        (click "Fire" "standup")
        (should (equal sent '(("ada" . "Standup: what are you on?"))))
        (cl-letf (((symbol-function 'pop-to-buffer) (lambda (buffer &rest _) (setq popped buffer))))
          (press "Open" "unstick"))
        (should (equal (buffer-file-name popped) (expand-file-name ".agent-workspace/monitors/unstick.el" project)))
        (kill-buffer popped)
        ;; Pause all, Resume all: drawn again once.
        (cl-letf* ((redraw (symbol-function 'agent-workspace--monitors-redraw))
                   ((symbol-function 'agent-workspace--monitors-redraw)
                    (lambda (app) (cl-incf redraws) (funcall redraw app))))
          (press "Pause all")
          (should (= redraws 1))
          (should (string-match-p "monitors · 0 on · 2 paused" (line)))
          (should (equal (buttons "standup") "⏵Resume⏵Open"))
          (should (equal (buttons "unstick") "⏵Resume⏵Open"))
          (should (equal (toolbar) "⏵ Resume all   ⏵ Reload"))
          (should (equal (sort (copy-sequence (agent-workspace--monitors-paused project)) #'string<)
                         '("standup" "unstick")))
          (setq redraws 0)
          (click "Resume all")
          (should (= redraws 1))
          (should (string-match-p "monitors · 2 on" (line)))
          (should (equal (toolbar) "⏵ Pause all   ⏵ Reload")))
        ;; Reload: a new file read.
        (agent-workspace-test-monitors-pane--write
         project "queue" "(agent-workspace-monitor :when (:every 60) :do (:send \"Check the queue.\" :to \"ada\"))")
        (press "Reload")
        (should (string-match-p "monitors · 3 on" (line)))
        (should (equal (buttons "queue") "⏵Pause⏵Fire⏵Open"))
        ;; Folded: its bar says the same.
        (agent-workspace-test-monitors-pane--on pane "TAB")
        (should (string-match-p "monitors · 3 on" (with-current-buffer bar (buffer-string))))
        ;; Not one of its buttons: said so.
        (with-current-buffer pane
          (should-error (agent-workspace--monitors-press "steer unstick") :type 'user-error))))))

(ert-deftest agent-workspace-monitors-pane/the-agent-keys-say-it-isn-t-one ()
  "On its bar or in its pane, the keys that act on an agent say it isn't
one, and do nothing."
  (agent-workspace-test-monitors-pane "agent-keys"
    (pcase-let ((`(,ada) (agent-workspace-test-monitors-pane--crew '("ada" "builder"))))
      (agent-workspace-open t)
      (dolist (buffer '(" *bar · monitors · agent-keys*" "*monitors · agent-keys*"))
        (when (equal buffer "*monitors · agent-keys*")
          (agent-workspace--monitors-open (agent-workspace--app project)))
        (with-current-buffer buffer
          (dolist (key '("i" "K" "r" "Z" "X" "e" "d" "M" "I" "L" "#" "v" "V"))
            (let ((command (key-binding (kbd key))))
              (should command)
              (should (string-match-p "isn.t an agent"
                                      (cadr (should-error (call-interactively command) :type 'user-error))))))))
      (should (eq (agent-workspace-agent-state ada) 'desk)))))

;; ====== ITS PANE ======

(ert-deftest agent-workspace-monitors-pane/its-firings-from-the-log ()
  "The recent firings: those waiting for their outcome and the crew's
log's, the newest first, each its time, monitor, agent, what it did and
its outcome in words; a monitor not trusted or refused in a box of its
own, with why.  Each row naming a monitor its monitor's, for its keys."
  (agent-workspace-test-monitors-pane "firings"
    (let ((now (float-time)))
      ;; In the log before the crew opens: each monitor's last firing read
      ;; with it.
      (agent-workspace--log-write project (list :kind 'monitor :monitor "unstick" :fired (round (- now 3600))
                                                :agent "linus" :event 'stalled :try 1 :did "sent linus: Say why."
                                                :outcome 'moved))
      (agent-workspace--log-write project (list :kind 'monitor :monitor "standup" :fired (round (- now 600))
                                                :agent "ada" :event 'daily :did "sent ada: Standup"
                                                :outcome 'still :by-you t))
      (agent-workspace-test-monitors-pane--crew '("ada" "builder"))
      (agent-workspace-test-monitors-pane--write project "wrong" "(agent-workspace-monitor :when (:soon) :do (:tell-user))")
      (let ((file (expand-file-name ".agent-workspace/monitors/later.el" project)))
        (with-temp-file file (insert "(agent-workspace-monitor :when (:every 5) :do (:tell-user))")))
      (agent-workspace--monitors-read project)
      (let ((figures (agent-workspace--monitors-figures project now)))
        (should (equal (mapcar #'car (plist-get figures :firings)) '("standup" "unstick")))
        (should (equal (list (plist-get figures :on) (plist-get figures :untrusted) (plist-get figures :refused))
                       '(2 1 1)))
        (agent-workspace-open t)
        (agent-workspace--monitors-open (agent-workspace--app project) t)
        (let ((text (with-current-buffer "*monitors · firings*" (substring-no-properties (buffer-string)))))
          (should (string-match-p "│ standup +│ ▌A ada +│ by you: sent ada: Standup +│ ada didn't move" text))
          ;; Each monitor's last firing in its row.
          (should (equal (agent-workspace-test-monitors-pane--cell text "standup" 1 4) "daily at 09:00"))
          (should (equal (agent-workspace-test-monitors-pane--cell text "standup" 1 6) "10m ago"))
          (should (equal (agent-workspace-test-monitors-pane--cell text "standup" 1 7) "ada didn't move"))
          (should (string-match-p "│ unstick +│ +linus +│ sent linus: Say why\\. +│ linus moved" text))
          (should (string-match-p "╭─ Not running · 2" text))
          (should (string-match-p "│ +later +│ not trusted +│ not trusted yet: M-x agent-workspace-trust-monitor" text))
          (should (string-match-p "│ +wrong +│ refused +│ its :when is" text)))
        (with-current-buffer "*monitors · firings*"
          (goto-char (point-min))
          (search-forward "linus moved")
          (should (equal (agent-workspace--monitors-at) "unstick"))
          (goto-char (point-min))
          (should-not (agent-workspace--monitors-at)))))))

(ert-deftest agent-workspace-monitors-pane/where-each-comes-from ()
  "Each monitor's row says where it comes from, last: a starter, what a
file of its name changed.  One turned off says off, dimmed, the file
that did on hover; the counts say how many are off."
  (let* ((figures (agent-workspace-test-monitors-pane--figures
                   :on 1 :off 1
                   :monitors (list (list :name "unstick" :status 'on :origin-text "starter, :when changed by project"
                                         :when-text "stalled 30m" :do-text "send to #lead: Report.")
                                   (list :name "restart" :status 'off
                                         :why "turned off by .agent-workspace/monitors/restart.el"
                                         :origin-text "starter, turned off by project"
                                         :when-text "idle 10m" :do-text "start it again, fresh"))))
         (text (substring-no-properties
                (agent-ui-render (agent-workspace--monitors-table-box figures) (list :width 160 :graphic nil))))
         (off (agent-workspace--monitors-status (cadr (plist-get figures :monitors)))))
    (should (equal (agent-workspace-test-monitors-pane--cell text "unstick" 1 9) "starter, :when changed by project"))
    (should (equal (agent-workspace-test-monitors-pane--cell text "restart" 1 9) "starter, turned off by project"))
    (should (equal (agent-workspace-test-monitors-pane--cell text "restart" 1 2) "off"))
    (should (eq (get-text-property 0 'face off) 'shadow))
    (should (equal (get-text-property 0 'help-echo off) "turned off by .agent-workspace/monitors/restart.el"))
    (should (equal (substring-no-properties (agent-workspace--monitors-counts figures)) "1 on · 1 off"))))

(ert-deftest agent-workspace-monitors-pane/temporary-ones-in-their-own-section ()
  "The temporary monitors in a box of their own after the others', each
monitor in one of them, each box counting its own: how each ends and who
made it (its agent, or the shell) in columns of their own, its When its
event alone, no From.  None temporary: no such box, the others' columns
as they were.  All temporary: no box of the others.  Those of both not
running in one box."
  (let* ((stays (list :name "unstick" :status 'on :origin-text "project"
                      :when-text "stalled 20m" :do-text "send: Say why."))
         (hers (list :name "wait-barbara" :status 'on :origin-text "temporary" :temporary t
                     :ends-text "once, until 18:30" :made-by "ada"
                     :when-text "barbara at rest" :do-text "send to ada: She rests."))
         (yours (list :name "wait-ci" :status 'paused :origin-text "temporary" :temporary t
                      :ends-text "until 19:00" :when-text "every 5m" :do-text "tell you: CI"))
         (later (list :name "later" :status 'untrusted :why "not trusted yet" :origin-text "temporary" :temporary t
                      :ends-text "once" :when-text "stuck" :do-text "tell you"))
         (boxes (lambda (&rest monitors)
                  (mapcar (lambda (component) (or (plist-get component :title) (plist-get component :id)))
                          (agent-workspace--monitors-components
                           (append (list :monitors monitors) (agent-workspace--monitors-tally monitors)
                                   (agent-workspace-test-monitors-pane--figures))
                           nil))))
         (figures (agent-workspace-test-monitors-pane--figures :monitors (list hers stays yours)))
         (text (substring-no-properties
                (agent-ui-render (agent-workspace--monitors-temporary-box figures nil) (list :width 180 :graphic nil))))
         (cell (lambda (name column) (agent-workspace-test-monitors-pane--cell text name 1 column)))
         (columns (lambda (box) (plist-get (car (plist-get box :children)) :columns))))
    (should (equal (mapcar #'substring-no-properties (funcall boxes hers stays yours later))
                   '("toolbar" "Monitors · 1 · 1 on" "Temporary monitors · 3 · 1 on · 1 paused · 1 not trusted"
                     "Not running · 1" "Recent firings")))
    (should (equal (mapcar #'substring-no-properties (funcall boxes stays))
                   '("toolbar" "Monitors · 1 · 1 on" "Recent firings")))
    (should (equal (mapcar #'substring-no-properties (funcall boxes hers))
                   '("toolbar" "Temporary monitors · 1 · 1 on" "Recent firings")))
    (should (equal (funcall columns (agent-workspace--monitors-table-box figures))
                   '("Monitor" "Status" "" "When" "Do" "Last fired" "Outcome" "Next")))
    (should (equal (funcall columns (agent-workspace--monitors-temporary-box figures nil))
                   '("Monitor" "Status" "" "When" "Ends" "Made by" "Do" "Last fired" "Outcome" "Next")))
    (should-not (string-search "unstick" text))
    (should (equal (funcall cell "wait-barbara" 4) "barbara at rest"))
    (should (equal (funcall cell "wait-barbara" 5) "once, until 18:30"))
    (should (equal (funcall cell "wait-barbara" 6) "ada"))
    (should (equal (funcall cell "wait-ci" 3) "⏵ Resume  ⏵ Open"))
    (should (equal (funcall cell "wait-ci" 5) "until 19:00"))
    (should (equal (funcall cell "wait-ci" 6) "shell"))))

(ert-deftest agent-workspace-monitors-pane/temporary-ones-come-and-go ()
  "With its pane open, the temporary monitors' box comes as one is made
and goes as the last one ends; the bar counts both boxes'.  The keys and
buttons act on its rows as on the others', Pause all and Resume all on
both."
  (agent-workspace-test-monitors-pane "temporary"
    (agent-workspace-test-monitors-pane--crew '("ada" "builder"))
    (agent-workspace-open t)
    (let ((pane "*monitors · temporary*"))
      (agent-workspace-test-monitors-pane--on " *bar · monitors · temporary*" "RET")
      (cl-labels ((text () (with-current-buffer pane (substring-no-properties (buffer-string))))
                  (line () (with-selected-window (get-buffer-window pane)
                             (substring-no-properties (agent-workspace--monitors-header-line))))
                  (paused () (sort (copy-sequence (agent-workspace--monitors-paused project)) #'string<))
                  ;; KEY typed at TARGET, after AFTER.
                  (on (after target key)
                    (with-current-buffer pane
                      (goto-char (point-min))
                      (when after (search-forward after))
                      (search-forward target)
                      (set-window-point (get-buffer-window pane) (1- (point))))
                    (agent-workspace-test-monitors-pane--on pane key)
                    (agent-workspace-test-due-timers)))
        (should-not (string-search "Temporary monitors" (text)))
        (agent-workspace-monitor-add project "rest" :when '(:every 60) :do '(:send "Look." :to "ada")
                                     :once t :made-by "ada")
        (agent-workspace-test-due-timers)
        (should (string-match-p "╭─ Monitors · 2 · 2 on\\(?:.\\|\n\\)*╭─ Temporary monitors · 1 · 1 on" (text)))
        (should (string-match-p "monitors · 3 on" (line)))
        (should (equal (agent-workspace-test-monitors-pane--whole-cell (text) "rest" 1 5) "once"))
        (should (equal (agent-workspace-test-monitors-pane--whole-cell (text) "rest" 1 6) "▌Aada"))
        ;; p on its row, then its Resume.
        (on "Temporary monitors" " rest " "p")
        (should (equal (paused) '("rest")))
        (on " rest " "⏵ Resume" "RET")
        (should-not (paused))
        ;; Its toolbar's, on both.
        (on nil "⏵ Pause all" "RET")
        (should (equal (paused) '("rest" "standup" "unstick")))
        (should (string-match-p "monitors · 0 on · 3 paused" (line)))
        (on nil "⏵ Resume all" "RET")
        (should-not (paused))
        ;; Fired once, it ends: its box gone, its firing kept.
        (on "Temporary monitors" " rest " "x")
        (should (equal sent '(("ada" . "Look."))))
        (agent-workspace-test-due-timers)
        (should-not (string-search "Temporary monitors" (text)))
        (should (string-search "╭─ Monitors · 2 · 2 on" (text)))
        (should (string-match-p "monitors · 2 on" (line)))))))

(ert-deftest agent-workspace-monitors-pane/each-line-of-a-wrapped-row-its-monitor-s ()
  "A row wrapped onto several lines (a long Why) is its monitor's on each
of them, for its keys; the table's other lines nobody's."
  (let ((figures (agent-workspace-test-monitors-pane--figures
                  :monitors (list (list :name "later" :status 'untrusted
                                        :why "not trusted yet: M-x agent-workspace-trust-monitor once its file is read")
                                  (list :name "wrong" :status 'refused
                                        :why "its :when is (:soon), not every, daily, stalled, hand or stuck")))))
    (with-temp-buffer
      (insert (agent-ui-render (agent-workspace--monitors-idle-box figures) (list :width 50 :graphic nil)))
      (agent-workspace--monitors-rows)
      (goto-char (point-min))
      (let ((lines nil))
        (while (not (eobp))
          ;; Its first cell (nil: a border's), its monitor.
          (push (list (when-let* ((cell (nth 1 (split-string (buffer-substring (line-beginning-position)
                                                                               (line-end-position))
                                                             "│"))))
                        (string-trim cell))
                      (get-text-property (line-beginning-position) 'agent-workspace-monitor))
                lines)
          (forward-line 1))
        (setq lines (nreverse lines))
        ;; Each wrapped: its first line named, the next not, both its.
        (should (member '("later" "later") lines))
        (should (member '("" "later") lines))
        (should (member '("wrong" "wrong") lines))
        (should (member '("" "wrong") lines))
        ;; Every other line nobody's.
        (dolist (line lines)
          (unless (member (car line) '("later" "wrong" ""))
            (should-not (cadr line))))))))

(defconst agent-workspace-test-monitors-pane--nudge
  "(agent-workspace-monitor :when (:every 60) :do (:send \"Monitor nudge: an agent has stalled (below). Check it, \
then nudge it or stop its hung command.
Tell the user what you found and what you did.\" :to \"ada\"))"
  "A monitor sending ada a message of two lines, longer than 50 characters.")

(ert-deftest agent-workspace-monitors-pane/its-do-and-did-whole-wrapped ()
  "A monitor's Do in its pane: its message whole, every line of it,
wrapped onto as many lines as it needs, its row as tall; a firing's long
Did the same.  Each line of a wrapped row its monitor's, for its keys.
In a narrow pane, in a terminal, the same.  Whole wherever its lines
break, whatever the time of day makes the columns' widths."
  (agent-workspace-test-monitors-pane "whole"
    (let ((now (float-time))
          (do (concat "send to ada: Monitor nudge: an agent has stalled (below). Check it, then nudge it or stop "
                      "its hung command.⏎Tell the user what you found and what you did."))
          (did (concat "sent ada (queued: busy), ken (not sent: ken's session is closed: k reopens it): "
                       "Monitor nudge: an agent has stalled (be…")))
      (agent-workspace-test-monitors-pane--write project "nudge" agent-workspace-test-monitors-pane--nudge)
      (agent-workspace--log-write project (list :kind 'monitor :monitor "nudge" :fired (round (- now 600))
                                                :agent "ada" :event 'every :did did :outcome 'moved))
      (agent-workspace-test-monitors-pane--crew '("ada" "builder"))
      (agent-workspace-open t)
      (agent-workspace--monitors-open (agent-workspace--app project) t)
      (with-current-buffer "*monitors · whole*"
        (let ((text (substring-no-properties (buffer-string))))
          (should (equal (agent-workspace-test-monitors-pane--whole-cell text "nudge" 1 5)
                         (agent-workspace-test-monitors-pane--whole do)))
          (should (equal (agent-workspace-test-monitors-pane--whole-cell text "nudge" 2 4)
                         (agent-workspace-test-monitors-pane--whole did)))
          ;; Its row as tall as its Do; a short one's Do a line, its row
          ;; as tall as its buttons (Pause, Fire, Open).
          (should (> (agent-workspace-test-monitors-pane--row-lines text "nudge") 3))
          (should (equal (agent-workspace-test-monitors-pane--cell text "unstick" 1 5) "send: Say why."))
          (should (<= (agent-workspace-test-monitors-pane--row-lines text "unstick") 3)))
        ;; The keys on its row's last line, its Do's end, and on its firing's:
        ;; lines not naming it.
        (cl-flet ((named (key) (string-trim (nth key (split-string (buffer-substring (line-beginning-position)
                                                                                     (line-end-position))
                                                                   "│")))))
          (let ((case-fold-search nil))
            (goto-char (point-min))
            (search-forward "did.")
            (should (equal (named 1) ""))
            (should (equal (agent-workspace--monitors-at) "nudge"))
            (search-forward "(be…")
            (should (equal (named 2) ""))
            (should (equal (agent-workspace--monitors-at) "nudge")))))
      ;; Narrow, in a terminal: its Do and Did whole, within its width.
      (let* ((figures (agent-workspace--monitors-figures project now))
             (text (substring-no-properties
                    (mapconcat (lambda (component) (agent-ui-render component (list :width 80 :graphic nil)))
                               (agent-workspace--monitors-components figures (agent-workspace-agents project))
                               "\n"))))
        (should (equal (agent-workspace-test-monitors-pane--whole-cell text "nudge" 1 5)
                       (agent-workspace-test-monitors-pane--whole do)))
        (should (equal (agent-workspace-test-monitors-pane--whole-cell text "nudge" 2 4)
                       (agent-workspace-test-monitors-pane--whole did)))
        (dolist (line (split-string text "\n"))
          (should (<= (string-width line) 80)))))))

(ert-deftest agent-workspace-monitors-pane/a-firing-s-message-whole ()
  "A firing that sent a long message of two lines: its Did in the pane
who it went to and the message whole, every line, wrapped as the Do
column's, no … cut.  So while it waits for its outcome, and once Emacs
starts again, read back from the crew's log's file.  A firing logged
before the whole was kept: its text as it was, cut."
  (agent-workspace-test-monitors-pane "message"
    (let ((now (float-time))
          (did (concat "by you: sent ada: Monitor nudge: an agent has stalled (below). Check it, then nudge it or "
                       "stop its hung command.⏎Tell the user what you found and what you did."))
          (old "sent linus: Monitor unstick: an agent has stalled (below). Ch…"))
      (agent-workspace-test-monitors-pane--write project "nudge" agent-workspace-test-monitors-pane--nudge)
      (agent-workspace--log-write project (list :kind 'monitor :monitor "unstick" :fired (round (- now 7200))
                                                :agent "linus" :event 'stalled :did old :outcome 'moved))
      (agent-workspace-test-monitors-pane--crew '("ada" "builder"))
      (agent-workspace-open t)
      (agent-workspace-monitor-fire project "nudge")
      (agent-workspace--monitors-open (agent-workspace--app project) t)
      (let ((text (with-current-buffer "*monitors · message*" (substring-no-properties (buffer-string)))))
        (should (equal (agent-workspace-test-monitors-pane--whole-cell text "nudge" 2 4)
                       (agent-workspace-test-monitors-pane--whole did)))
        (should (equal (agent-workspace-test-monitors-pane--whole-cell text "unstick" 2 4)
                       (agent-workspace-test-monitors-pane--whole old))))
      ;; Emacs starting again: the crew closed (its firing's outcome unknown,
      ;; written), its log read anew from its file.
      (agent-workspace--close-app project)
      (agent-workspace-close project)
      (agent-workspace--monitors-stop project)
      (agent-workspace--log-flush project)
      (clrhash agent-workspace--logs)
      (agent-workspace--monitors-start project)
      (let ((text (substring-no-properties
                   (mapconcat (lambda (component) (agent-ui-render component (list :width 100 :graphic nil)))
                              (agent-workspace--monitors-components
                               (agent-workspace--monitors-figures project (float-time)) nil)
                              "\n"))))
        (should (equal (agent-workspace-test-monitors-pane--whole-cell text "nudge" 2 4)
                       (agent-workspace-test-monitors-pane--whole did)))
        (should (equal (agent-workspace-test-monitors-pane--whole-cell text "unstick" 2 4)
                       (agent-workspace-test-monitors-pane--whole old)))))))

(ert-deftest agent-workspace-monitors-pane/the-short-form-elsewhere ()
  "Its whole Do in the pane only: the room's line, a firing's :did (the
folded bar's; the crew's log keeps its :did-whole beside it) and
`agent-workspace-monitors' say its message's first line cut to 50
characters."
  (agent-workspace-test-monitors-pane "short"
    (let ((said nil)
          (short "Monitor nudge: an agent has stalled (below). Chec…"))
      (agent-workspace-test-monitors-pane--write project "nudge" agent-workspace-test-monitors-pane--nudge)
      (agent-workspace-test-monitors-pane--crew '("ada" "builder"))
      (agent-workspace-open t)
      (let ((agent-workspace-room-post-functions (list (lambda (_project entry) (push entry said)))))
        (agent-workspace-monitor-fire project "nudge"))
      (should (string-match-p "Monitor nudge: an agent has stalled" (cdr (car sent))))
      (should (equal (plist-get (car said) :text) (concat "every 1h, run by you: sent ada: " short)))
      (let ((monitor (agent-workspace--monitor-get project "nudge")))
        (should (equal (plist-get (car (plist-get monitor :pending)) :did) (concat "sent ada: " short))))
      (should (equal (plist-get (seq-find (lambda (monitor) (equal (plist-get monitor :name) "nudge"))
                                          (agent-workspace-monitors project))
                                :do-text)
                     (concat "send to ada: " short))))))

(ert-deftest agent-workspace-monitors-pane/its-firings-waiting ()
  "A monitor's firings waiting for their outcome, the oldest first, as its
crew's log will have them (`agent-workspace-monitor-pending'): its
agent's name, what it did, no outcome yet.  None for a monitor not
fired, nor one it hasn't, nor with its crew closed."
  (agent-workspace-test-monitors-pane "pending"
    (agent-workspace-test-monitors-pane--write project "nudge" agent-workspace-test-monitors-pane--nudge)
    (agent-workspace-test-monitors-pane--crew '("ada" "builder"))
    (agent-workspace-open t)
    (should-not (agent-workspace-monitor-pending project "nudge"))
    (agent-workspace-monitor-fire project "nudge")
    (agent-workspace-monitor-fire project "nudge")
    (let ((pending (agent-workspace-monitor-pending project "nudge")))
      (should (= (length pending) 2))
      (should (<= (plist-get (car pending) :time) (plist-get (cadr pending) :time)))
      (should (equal (plist-get (car pending) :agent) "ada"))
      (should (string-prefix-p "sent ada: Monitor nudge" (plist-get (car pending) :did)))
      (should (plist-member (car pending) :outcome))
      (should-not (plist-get (car pending) :outcome)))
    (should-not (agent-workspace-monitor-pending project "nobody"))
    (agent-workspace--close-app project)
    (agent-workspace-close project)
    (agent-workspace--monitors-stop project)
    (should-not (agent-workspace-monitor-pending project "nudge"))))

(provide 'agent-workspace-monitors-pane-tests)

;;; agent-workspace-monitors-pane-tests.el ends here
