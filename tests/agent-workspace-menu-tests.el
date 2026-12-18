;;; agent-workspace-menu-tests.el --- Tests for Agent workspace: ?'s menu  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-menu.el: ? opens a menu (transient's) of the keys of the
;; view it's pressed in, grouped, its keys read from the view's map: across
;; the bottom of the frame, its full width, whatever
;; `transient-display-buffer-action' says (other menus still where it puts
;; them); a key in it runs its command in the view, at point; q, ? and C-g
;; close it, the windows as they were.  Keys typed as a keyboard macro, as
;; the command loop runs them (transient's keymaps and hooks).

;;; Code:

(require 'agent-workspace-test-helper)

(transient-define-prefix agent-workspace-test-menu--other ()
  "Another menu: where `transient-display-buffer-action' puts it."
  [("x" "nothing" ignore)])

(defmacro agent-workspace-test-menu--view (map &rest body)
  "BODY in a view whose keys are MAP's, its window selected, the cursor on
its second line; the issue list a side window on the left, as in the app.
Other menus open below the selected window, as Doom has them."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (agent-workspace-test-frame-size 160 40)
     (let ((transient-display-buffer-action '(display-buffer-below-selected))
           (view (get-buffer-create "*a view*")))
       (unwind-protect
           (progn
             (display-buffer-in-side-window (get-buffer-create "*the issues*")
                                            '((side . left) (window-width . 50)))
             (switch-to-buffer view)
             (insert "one\ntwo\nthree\n")
             (goto-char (point-min))
             (forward-line 1)
             (use-local-map ,map)
             ,@body)
         (when (get-buffer-window " *transient*")
           (execute-kbd-macro (kbd "C-g")))
         (kill-buffer view)
         (kill-buffer "*the issues*")))))

(defun agent-workspace-test-menu--window ()
  "The menu's window, or nil."
  (get-buffer-window " *transient*"))

(defun agent-workspace-test-menu--lines ()
  "The menu's lines, as it shows them."
  (with-current-buffer " *transient*"
    (split-string (buffer-substring-no-properties (point-min) (point-max)) "\n")))

(defun agent-workspace-test-menu--windows ()
  "The frame's windows: (BUFFER-NAME WIDTH HEIGHT), in order."
  (mapcar (lambda (w) (list (buffer-name (window-buffer w)) (window-total-width w) (window-total-height w)))
          (window-list nil 'nomini (frame-first-window))))

(ert-deftest agent-workspace-menu/across-the-frame-s-bottom ()
  "? opens the menu across the bottom of the frame, its full width (under
the issue list too), its groups side by side, though other menus open
below the selected window; C-g closes it, the windows as they were."
  (agent-workspace-test-menu--view agent-workspace-branches-mode-map
    (let ((before (agent-workspace-test-menu--windows)))
      (execute-kbd-macro "?")
      (let ((window (agent-workspace-test-menu--window)))
        (should (window-live-p window))
        (should (eq (window-parameter window 'window-side) 'bottom))
        (should (= (window-total-width window) (window-total-width (frame-root-window))))
        (should (window-at-side-p window 'bottom))
        (should (window-at-side-p window 'left))
        ;; The groups side by side: their titles on one line.
        (should (string-match-p "\\`Here +The agent +Hands +The app *\\'"
                                (car (agent-workspace-test-menu--lines))))
        ;; The view's selected still: what a key runs, runs there.
        (should (eq (window-buffer (selected-window)) (get-buffer "*a view*"))))
      (execute-kbd-macro (kbd "C-g"))
      (should-not (agent-workspace-test-menu--window))
      (should (equal (agent-workspace-test-menu--windows) before))
      ;; The user's setting as it was, for every other menu.
      (should (equal transient-display-buffer-action '(display-buffer-below-selected)))
      ;; Another menu (as magit's), from a key of the view's.
      (let ((map (make-sparse-keymap)))
        (set-keymap-parent map (current-local-map))
        (define-key map "Y" #'agent-workspace-test-menu--other)
        (use-local-map map))
      (execute-kbd-macro "Y")
      (let ((window (agent-workspace-test-menu--window)))
        (should (window-live-p window))
        (should-not (window-parameter window 'window-side))
        (should (< (window-total-width window) (window-total-width (frame-root-window))))
        (should (eq (window-in-direction 'above window) (get-buffer-window "*a view*")))))))

(ert-deftest agent-workspace-menu/its-rows ()
  "Each row: its keys joined (j/k, RET/l/o) and padded to its group's
widest, the labels lined up; q's row saying q closes the menu, and what q
does once it's closed."
  (agent-workspace-test-menu--view agent-workspace-issues-mode-map
    (execute-kbd-macro "?")
    (let* ((lines (agent-workspace-test-menu--lines))
           (column (lambda (text)
                     (let ((line (seq-find (lambda (line) (string-search text line)) lines)))
                       (should line)
                       (string-search text line)))))
      (should (seq-find (lambda (line) (string-match-p "^ j/k +next / previous issue" line)) lines))
      (should (seq-find (lambda (line) (string-match-p "^ RET/l/o +the issue, in the stage's place" line)) lines))
      ;; Here's labels lined up, past its widest keys (RET/l/o).
      (should (= (funcall column "next / previous issue") (funcall column "the issue, in the stage's place")))
      (should (= (funcall column "next / previous issue") (funcall column "give it to an agent")))
      (should (= (funcall column "next / previous issue") (+ 1 (length "RET/l/o") 1)))
      ;; The app's: gR's and c's.
      (should (= (funcall column "new agent or crew") (funcall column "read crew.json again")))
      (should (seq-find (lambda (line) (string-search "close; then q: leave" line)) lines))
      ;; ? itself isn't a row: it closes the menu.
      (should-not (seq-find (lambda (line) (string-search "these keys" line)) lines)))))

(ert-deftest agent-workspace-menu/a-key-runs-its-command-there ()
  "A key in the menu runs its command in the view ? was pressed in, the
cursor where it was, the menu closed first: a row's first key, its others
(k of j/k, o of RET/l/o), one of the app's."
  (let ((ran nil))
    (cl-letf (((symbol-function 'agent-workspace-issue-give)
               (lambda () (interactive) (push (list 'give (buffer-name) (line-number-at-pos)) ran)))
              ((symbol-function 'agent-workspace-issue-previous)
               (lambda () (interactive) (push (list 'previous (buffer-name) (line-number-at-pos)) ran)))
              ((symbol-function 'agent-workspace-issue-open)
               (lambda () (interactive)
                 (push (list 'open (buffer-name) (line-number-at-pos) (agent-workspace-test-menu--window)) ran)))
              ((symbol-function 'agent-workspace-interrupt-here)
               (lambda () (interactive) (push (list 'interrupt (buffer-name) (line-number-at-pos)) ran))))
      (agent-workspace-test-menu--view agent-workspace-issues-mode-map
        (execute-kbd-macro "?t")
        (execute-kbd-macro "?k")
        (execute-kbd-macro "?o")
        (execute-kbd-macro "?i")
        (should-not (agent-workspace-test-menu--window))
        (should (equal (nreverse ran)
                       '((give "*a view*" 2) (previous "*a view*" 2) (open "*a view*" 2 nil)
                         (interrupt "*a view*" 2))))))))

(ert-deftest agent-workspace-menu/q-and-?-close-it ()
  "q and ? close the menu, nothing run: not the view's q (the stage again,
in the branches' view), nor ? again."
  (let ((ran nil))
    (cl-letf (((symbol-function 'agent-workspace-branches-quit)
               (lambda () (interactive) (push 'quit ran))))
      (agent-workspace-test-menu--view agent-workspace-branches-mode-map
        (let ((before (agent-workspace-test-menu--windows)))
          (execute-kbd-macro "?")
          (should (seq-find (lambda (line) (string-search "close; then q: the stage again" line))
                            (agent-workspace-test-menu--lines)))
          (execute-kbd-macro "q")
          (should-not (agent-workspace-test-menu--window))
          (execute-kbd-macro "??")
          (should-not (agent-workspace-test-menu--window))
          (should (equal (agent-workspace-test-menu--windows) before))
          (should-not ran)
          ;; Closed, q is the view's again.
          (execute-kbd-macro "q")
          (should (equal ran '(quit))))))))

(ert-deftest agent-workspace-menu/in-an-agent-s-session ()
  "In an agent's session, the menu has its prefix map's keys: ] and [ the
next and previous agent, the app's."
  (with-temp-buffer
    (setq major-mode 'agent-shell-mode)
    (let ((groups (agent-workspace--menu-groups)))
      (should (member '((("]" . agent-workspace-next) ("[" . agent-workspace-previous)) "next / previous agent")
                      (cdr (assoc "Here" groups))))
      (should (member '((("q" . transient-quit-one)) "close; then q: leave") (cdr (assoc "The app" groups)))))))

;;; agent-workspace-menu-tests.el ends here
