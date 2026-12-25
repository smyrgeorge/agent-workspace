;;; agent-workspace-favourites-tests.el --- Tests for Agent workspace: favourites  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-favourites.el: favourite agents. The lead one by default,
;; * marking or unmarking one (on its bar, in the issue list, in its session
;; after the prefix), favourites first on the stage in the order marked, the
;; minimap, j / k and M-] / M-[ following it; a star before a favourite's
;; name, the others' names lined up, the pulse's too; M-* through them,
;; wrapping, in a terminal too, only in the app; one forgotten dropping out,
;; one renamed staying. crew.json's side: agent-workspace-saved-tests.el.
;; Agents' sessions plain buffers (no agent runs); bd not run. A terminal's
;; glyphs (batch).

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defun agent-workspace-test-favourites--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awf/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (call-process "git" nil nil nil "init" "-q" "-b" "main")
      (write-region "hello\n" nil "README")
      (call-process "git" nil nil nil "add" "README")
      (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defmacro agent-workspace-test-favourites (name &rest body)
  "BODY in a new project NAME (`project'), a frame 160x40, no app or crew
before or after, none of its favourites marked; agents' sessions plain
buffers (no agent runs), at the desk; bd not run; the minimap off, the
pulse off (their own tests below turn them on)."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-favourites--project ,name))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--favourites (make-hash-table :test #'equal))
            (agent-workspace-minimap nil)
            (agent-workspace-pulse nil))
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
                 ;; crew.json not written here (saved-tests.el's).
                 ((symbol-function 'agent-workspace--crew-save-soon) #'ignore))
         (unwind-protect (progn ,@body)
           (dolist (project (hash-table-keys agent-workspace--apps))
             (agent-workspace--close-app project))
           (agent-workspace-close-all)
           (set-frame-parameter nil 'agent-workspace nil))))))

(defun agent-workspace-test-favourites--crew (&rest specs)
  "Agents made from SPECS ((NAME ROLE)...): the agents."
  (mapcar (lambda (spec) (agent-workspace-create :role (cadr spec) :name (car spec)))
          specs))

(defun agent-workspace-test-favourites--stage ()
  "The agents on the stage, top to bottom: a pane's or a bar's each."
  (delq nil (mapcar (lambda (window) (window-parameter window 'agent-workspace-pane))
                    (window-list nil 'nomini (frame-first-window)))))

(defun agent-workspace-test-favourites--names (agents)
  "AGENTS' names."
  (mapcar #'agent-workspace-agent-name agents))

(defun agent-workspace-test-favourites--key (key &optional graphic)
  "KEY's command (`kbd' syntax) as typed in the selected window, its buffer
current; GRAPHIC: in a graphical frame (batch's is a terminal's)."
  (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) graphic)))
    (key-binding (kbd key))))

(defun agent-workspace-test-favourites--press (key window &optional graphic)
  "KEY typed in WINDOW (selected, its buffer current): its command run there.
GRAPHIC: looked up in a graphical frame (run in batch's, drawing nothing
for a window system there is none of)."
  (select-window window)
  (with-current-buffer (window-buffer window)
    (let ((command (agent-workspace-test-favourites--key key graphic)))
      (should command)
      (call-interactively command))))

(defun agent-workspace-test-favourites--line (agent)
  "AGENT's bar's text, 120 columns."
  (substring-no-properties (agent-workspace-line agent 120 nil t)))

(defun agent-workspace-test-favourites--name-column (agent)
  "The column AGENT's name starts at on its bar."
  (let ((line (agent-workspace-test-favourites--line agent)))
    (string-width (substring line 0 (string-search (agent-workspace-agent-name agent) line)))))

;; ====== THE LEAD, FIRST ======

(ert-deftest agent-workspace-favourites/the-lead-first-by-default ()
  "None marked or unmarked yet: the crew's lead is a favourite, first on the
stage, the others in the crew's order; a star before its name, a blank as
wide before the others', their names lined up.  A crew without a lead has
no favourite: no blank."
  (agent-workspace-test-favourites "lead-first"
    (pcase-let ((`(,ada ,lea ,ken) (agent-workspace-test-favourites--crew
                                    '("ada" "builder") '("lea" "lead") '("ken" "builder"))))
      (should (eq (agent-workspace--favourites-saved project) :lead))
      (should (equal (agent-workspace--favourite-names project) '("lea")))
      (should (equal (agent-workspace--stage-ordered project)
                     (cons lea (remq lea (agent-workspace--ordered project)))))
      (agent-workspace-open t)
      (should (equal (agent-workspace-test-favourites--stage) (agent-workspace--stage-ordered project)))
      ;; The star before lea's name, blanks before the others': lined up.
      (should (string-match-p "▌L ★ lea" (agent-workspace-test-favourites--line lea)))
      (should (string-match-p "▌A   ada" (agent-workspace-test-favourites--line ada)))
      (should (= (agent-workspace-test-favourites--name-column ada)
                 (agent-workspace-test-favourites--name-column lea)
                 (agent-workspace-test-favourites--name-column ken)
                 7))
      ;; The lead forgotten: no favourite, no blank.
      (agent-workspace-forget lea 'keep)
      (should-not (agent-workspace--favourites project))
      (should (equal (agent-workspace--stage-ordered project) (agent-workspace--ordered project)))
      (should (= (agent-workspace-test-favourites--name-column ada) 5))
      (should (equal (agent-workspace-test-favourites--stage) (list ada ken))))))

;; ====== * ======

(ert-deftest agent-workspace-favourites/star-marks-and-unmarks ()
  "* on a bar marks its agent, last in the order marked, or unmarks it; in
the issue list and in its session after the prefix too.  The lead unmarked
stays so; none marked, no favourite (the lead neither).  The stage laid
out again in the new order, the lines' stars and blanks drawn again."
  (agent-workspace-test-favourites "star"
    (pcase-let ((`(,ada ,lea ,ken) (agent-workspace-test-favourites--crew
                                    '("ada" "builder") '("lea" "lead") '("ken" "builder"))))
      (agent-workspace-open t)
      (agent-workspace-select lea)
      ;; * on ken's bar: after lea.
      (agent-workspace-test-favourites--press "*" (get-buffer-window (agent-workspace--bar-buffer ken)))
      (should (equal (agent-workspace--favourite-names project) '("lea" "ken")))
      (should (equal (agent-workspace-test-favourites--names (agent-workspace-test-favourites--stage))
                     '("lea" "ken" "ada")))
      (should (string-match-p "▌K ★ ken" (agent-workspace-test-favourites--line ken)))
      ;; * on lea's (its pane open: its session's prefix): unmarked, ken first.
      (with-current-buffer (agent-workspace-agent-buffer lea)
        (should (eq (lookup-key agent-workspace-session-map "*") #'agent-workspace-favourite-here))
        (call-interactively (lookup-key agent-workspace-session-map "*")))
      (should (equal (agent-workspace--favourite-names project) '("ken")))
      (should (equal (agent-workspace-test-favourites--names (agent-workspace-test-favourites--stage))
                     '("ken" "ada" "lea")))
      (should (string-match-p "▌L   lea" (agent-workspace-test-favourites--line lea)))
      ;; Unmarked, the lead stays so: ken unmarked too, none.
      (agent-workspace-test-favourites--press "*" (get-buffer-window (agent-workspace--bar-buffer ken)))
      (should (equal (agent-workspace--favourites-saved project) nil))
      (should-not (agent-workspace--favourites project))
      (should (= (agent-workspace-test-favourites--name-column lea) 5))
      ;; In the issue list, the selected one's (no issue at point): ada.
      (agent-workspace-select ada)
      (with-selected-window (get-buffer-window (agent-workspace--issues-buffer project))
        (should (eq (agent-workspace-test-favourites--key "*") #'agent-workspace-favourite-here))
        (call-interactively #'agent-workspace-favourite-here))
      (should (equal (agent-workspace--favourite-names project) '("ada")))
      ;; ? names it, and M-*.
      (let ((groups (with-selected-window (get-buffer-window (agent-workspace--issues-buffer project))
                      (agent-workspace--help-groups (agent-workspace--help-map)))))
        (should (member '((("*" . agent-workspace-favourite-here)) "favourite or not")
                        (cdr (assoc "The agent" groups))))
        (should (member '((("M-*" . agent-workspace-favourite-next)) "the next favourite")
                        (cdr (assoc "The app" groups))))))))

;; ====== PINNED ======

(ert-deftest agent-workspace-pins/p-pins-and-unpins ()
  "p on a bar pins its agent, or unpins it, in its session after the prefix
too: a pin after its name, drawn at once; ? names it.  One made for one job:
refused."
  (agent-workspace-test-favourites "pins"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-favourites--crew '("ada" "builder") '("ken" "builder"))))
      (agent-workspace-open t)
      (agent-workspace-select ada)
      (should-not (string-search "⚲" (agent-workspace-test-favourites--line ken)))
      (let ((bar (lambda () (get-buffer-window (agent-workspace--bar-buffer ken)))))
        (agent-workspace-test-favourites--press "p" (funcall bar))
        (should (agent-workspace-pinned-p ken))
        (should-not (agent-workspace-pinned-p ada))
        (should (string-search "ken ⚲ · builder" (agent-workspace-test-favourites--line ken)))
        (let ((groups (with-selected-window (funcall bar) (agent-workspace--help-groups (agent-workspace--help-map)))))
          (should (member '((("p" . agent-workspace-pin-here)) "pinned or not") (cdr (assoc "The agent" groups)))))
        (with-current-buffer (agent-workspace-agent-buffer ken)
          (call-interactively (lookup-key agent-workspace-session-map "p")))
        (should-not (agent-workspace-pinned-p ken)))
      (puthash ken (list :maker nil) agent-workspace--once)
      (should-error (agent-workspace-pin ken t) :type 'user-error)
      (should-not (agent-workspace-pinned-p ken))
      (remhash ken agent-workspace--once))))

;; ====== THE STAGE'S ORDER ======

(ert-deftest agent-workspace-favourites/j-k-and-m-brackets-follow-the-stage ()
  "j / k on the bars and M-] / M-[ go through the agents in the stage's
order: its favourites first."
  (agent-workspace-test-favourites "order-keys"
    (pcase-let ((`(,ada ,lea ,ken) (agent-workspace-test-favourites--crew
                                    '("ada" "builder") '("lea" "lead") '("ken" "builder"))))
      (agent-workspace-open t)
      (agent-workspace--favourite-set ken t)
      ;; lea, ken, ada: j on lea's bar, ken; on ada's, lea (wrapping); k
      ;; on ada's, ken.
      (agent-workspace-select ada)
      (should (equal (agent-workspace-test-favourites--names (agent-workspace-test-favourites--stage))
                     '("lea" "ken" "ada")))
      (agent-workspace-test-favourites--press "j" (get-buffer-window (agent-workspace--bar-buffer lea)))
      (should (eq (agent-workspace--app-selected (agent-workspace--app project)) ken))
      (agent-workspace-test-favourites--press "j" (get-buffer-window (agent-workspace--bar-buffer ada)))
      (should (eq (agent-workspace--app-selected (agent-workspace--app project)) lea))
      (agent-workspace-test-favourites--press "k" (get-buffer-window (agent-workspace--bar-buffer ada)))
      (should (eq (agent-workspace--app-selected (agent-workspace--app project)) ken))
      ;; M-] from ken: ada, then lea (wrapping); M-[ back to ada.
      (agent-workspace-test-favourites--press "M-]" (selected-window) t)
      (should (eq (window-buffer) (agent-workspace-agent-buffer ada)))
      (agent-workspace-test-favourites--press "M-]" (selected-window) t)
      (should (eq (window-buffer) (agent-workspace-agent-buffer lea)))
      (agent-workspace-test-favourites--press "M-[" (selected-window) t)
      (should (eq (window-buffer) (agent-workspace-agent-buffer ada))))))

(ert-deftest agent-workspace-favourites/the-minimap-follows-the-stage ()
  "The minimap's lanes in the stage's order, its favourites first, drawn
again as one is marked."
  (agent-workspace-test-favourites "minimap"
    (let ((agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
          (agent-workspace--minimap-shown (make-hash-table :test #'equal))
          (agent-workspace-minimap t)
          (soon nil))
      (pcase-let ((`(,_ada ,_lea ,ken) (agent-workspace-test-favourites--crew
                                        '("ada" "builder") '("lea" "lead") '("ken" "builder"))))
        (cl-flet ((lanes ()
                    (mapcar (lambda (lane)
                              (agent-workspace-agent-name (get-text-property 0 'agent-workspace-minimap-agent lane)))
                            (car (agent-workspace--minimap-parts project 60)))))
          (should (equal (lanes) '("lea" "ada" "ken")))
          (cl-letf (((symbol-function 'agent-workspace--minimap-soon) (lambda (p) (push p soon))))
            (agent-workspace--favourite-set ken t))
          (should (equal soon (list project)))
          (should (equal (lanes) '("lea" "ken" "ada"))))))))

(ert-deftest agent-workspace-favourites/the-pulse-lined-up ()
  "With a favourite in the crew, the pulse's name in the agents' names'
column still: two blanks before it, as the others' before theirs."
  (agent-workspace-test-favourites "pulse"
    (pcase-let ((`(,ada ,lea) (agent-workspace-test-favourites--crew '("ada" "builder") '("lea" "lead"))))
      (let ((figures (list :today 0 :working 0 :nap 0 :hand 0)))
        (cl-letf (((symbol-function 'agent-workspace--pulse-figures-of) (lambda (&rest _) figures)))
          (cl-flet ((column ()
                      (let ((pulse (substring-no-properties (agent-workspace--pulse-line-of project 120 nil t))))
                        (string-width (substring pulse 0 (string-search "pulse" pulse))))))
            (should (= (column)
                       (agent-workspace-test-favourites--name-column ada)
                       (agent-workspace-test-favourites--name-column lea)
                       7))
            ;; None: no blank, as the agents'.
            (agent-workspace--favourite-set lea nil)
            (should (= (column) (agent-workspace-test-favourites--name-column ada) 5))))))))

;; ====== M-* ======

(ert-deftest agent-workspace-favourites/m-star-through-them ()
  "M-* from the selected agent to the next favourite, in the order marked,
wrapping, the cursor in its session; from one not a favourite, the first.
From the issue list, a bar, a session; in a terminal too.  Outside the
app, not its; none, said."
  (agent-workspace-test-favourites "m-star"
    (pcase-let ((`(,ada ,lea ,ken) (agent-workspace-test-favourites--crew
                                    '("ada" "builder") '("lea" "lead") '("ken" "builder"))))
      (cl-flet ((session (agent) (agent-workspace-agent-buffer agent)))
        (switch-to-buffer (get-buffer-create "mine"))
        (agent-workspace-open t)
        (agent-workspace--favourite-set ken t)
        (agent-workspace-select ada)
        ;; From the issue list, ada no favourite: the first, lea.
        (agent-workspace-test-favourites--press "M-*" (get-buffer-window (agent-workspace--issues-buffer project)))
        (should (eq (window-buffer) (session lea)))
        ;; From lea's session, in a terminal: ken, then lea (wrapping).
        (should (eq (agent-workspace-test-favourites--key "M-*") #'agent-workspace-favourite-next))
        (agent-workspace-test-favourites--press "M-*" (selected-window))
        (should (eq (window-buffer) (session ken)))
        (agent-workspace-test-favourites--press "M-*" (selected-window) t)
        (should (eq (window-buffer) (session lea)))
        ;; From ada's bar, lea selected: ken.
        (agent-workspace-test-favourites--press "M-*" (get-buffer-window (agent-workspace--bar-buffer ada)))
        (should (eq (window-buffer) (session ken)))
        (should (eq (agent-workspace--app-selected (agent-workspace--app project)) ken))
        ;; None: said, nothing selected.
        (agent-workspace--favourite-set lea nil)
        (agent-workspace--favourite-set ken nil)
        (should (equal (cadr (should-error (agent-workspace-favourite-next) :type 'user-error))
                       "No favourite agent: * on a bar marks one"))
        ;; The app left: M-* isn't its.
        (agent-workspace-leave)
        (should (eq (window-buffer) (get-buffer "mine")))
        (should-not (eq (agent-workspace-test-favourites--key "M-*" t) #'agent-workspace-favourite-next))))))

;; ====== FORGOTTEN, RENAMED ======

(ert-deftest agent-workspace-favourites/forgotten-drops-out-renamed-stays ()
  "A favourite forgotten: out of the favourites, an agent made later with its
name not one.  One renamed: still a favourite, in its place."
  (agent-workspace-test-favourites "forgotten"
    (pcase-let ((`(,ada ,ken ,sam) (agent-workspace-test-favourites--crew
                                    '("ada" "builder") '("ken" "builder") '("sam" "builder"))))
      (agent-workspace--favourite-set ken t)
      (agent-workspace--favourite-set ada t)
      (agent-workspace--favourite-set sam t)
      (should (equal (agent-workspace--favourite-names project) '("ken" "ada" "sam")))
      (agent-workspace-forget ken 'remove)
      (should (equal (agent-workspace--favourite-names project) '("ada" "sam")))
      (agent-workspace-rename ada "amy")
      (should (equal (agent-workspace--favourite-names project) '("amy" "sam")))
      (should (agent-workspace--favourite-p ada))
      (let ((ken (agent-workspace-create :role "builder" :name "ken")))
        (should-not (agent-workspace--favourite-p ken))))))

(provide 'agent-workspace-favourites-tests)

;;; agent-workspace-favourites-tests.el ends here
