;;; agent-workspace-panels-tests.el --- Tests for Agent workspace: panels  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-panels.el: an agent's panels. A project dashboard
;; opened from two agents' worktrees: one each, named after them, never
;; shown in a pane; trusted as their project; closed when the agent is put to
;; sleep or killed, kept across a restart; yours from the main checkout its
;; own. In a throwaway git repository; sessions are plain buffers.

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

(defconst agent-workspace-test-panels--panel
  ";;; tests.el --- Agent UI panel -*- lexical-binding: t; -*-
(agent-ui-dashboard
 :version 1
 :ui (:type \"text\" :id \"t\" :text \"\")
 :every 60
 :fetch (lambda (panel) (agent-ui-dashboard-update panel \"t\" :text default-directory)))
"
  "A panel showing where it runs.")

(defmacro agent-workspace-test-panels (&rest body)
  "BODY in a project with a committed panel, tests (`project'), its crew of
ada and ken (agents' sessions plain buffers), the trust file the test's own;
its panels and crew closed after."
  (declare (indent 0))
  `(agent-workspace-test-with-reset
     (let* ((project (file-name-as-directory
                      (file-truename (make-temp-file (agent-workspace-test-tmp-file "awp-") t))))
            (default-directory project)
            (agent-ui-trust-file (agent-workspace-test-tmp-file (format "awp-trust-%s.eld" (random 100000))))
            (agent-workspace--crews (make-hash-table :test #'equal)))
       (make-directory (expand-file-name ".agent-ui/dashboards" project) t)
       (with-temp-file (expand-file-name ".agent-ui/dashboards/tests.el" project) (insert agent-workspace-test-panels--panel))
       (call-process "git" nil nil nil "init" "-q" "-b" "main")
       (call-process "git" nil nil nil "add" ".")
       (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first")
       (cl-letf (((symbol-function 'agent-workspace--start)
                  (lambda (agent)
                    (let ((buffer (get-buffer-create (agent-workspace-buffer-name agent))))
                      (with-current-buffer buffer (setq agent-workspace--agent agent))
                      (setf (agent-workspace-agent-buffer agent) buffer)
                      (agent-workspace--set-state agent 'desk)
                      buffer)))
                 ((symbol-function 'agent-workspace--stop)
                  (lambda (agent state &rest _)
                    (when (buffer-live-p (agent-workspace-agent-buffer agent))
                      (kill-buffer (agent-workspace-agent-buffer agent)))
                    (setf (agent-workspace-agent-buffer agent) nil)
                    (agent-workspace--set-state agent state)
                    nil)))
         (unwind-protect
             (let ((ada (agent-workspace-create :role "builder" :name "ada"))
                   (ken (agent-workspace-create :role "builder" :name "ken")))
               ;; Not every test reads both.
               (ignore ada ken)
               ,@body)
           (agent-workspace-close-all)
           (dolist (buffer (buffer-list))
             (when (buffer-local-value 'agent-ui-dashboards--state buffer)
               (kill-buffer buffer))))))))

(defun agent-workspace-test-panels--open (dir)
  "Panel tests opened as an agent's request opens it, from DIR."
  (agent-ui-open-dashboard "tests" dir t))

(ert-deftest agent-workspace-panels/one-each-in-its-worktree ()
  "Opened from two agents' worktrees: one each, \"tests · ada\" and \"tests ·
ken\", rooted there, shown in no pane; theirs; yours from the main checkout
its own, shown."
  (agent-workspace-test-panels
    (agent-ui-trust-project project)
    (let ((a (agent-workspace-test-panels--open (agent-workspace-agent-worktree ada)))
          (k (agent-workspace-test-panels--open (agent-workspace-agent-worktree ken)))
          (mine (agent-workspace-test-panels--open project)))
      (should (equal (mapcar #'buffer-name (list a k mine))
                     (list "Agent UI: tests · ada" "Agent UI: tests · ken"
                           (format "Agent UI: tests (%s)" (file-name-nondirectory (directory-file-name project))))))
      (should (equal (file-truename (agent-ui-dashboards--root (buffer-local-value 'agent-ui-dashboards--state a)))
                     (file-truename (agent-workspace-agent-worktree ada))))
      (should-not (get-buffer-window a t))
      (should-not (get-buffer-window k t))
      (should (get-buffer-window mine t))
      (should (equal (agent-workspace-agent-panels ada) (list a)))
      (should (equal (agent-workspace-agent-panels ken) (list k)))
      (should (eq (agent-workspace--panel-agent a) ada))
      (should-not (agent-workspace--panel-agent mine))
      ;; Opened again: the same one.
      (should (eq (agent-workspace-test-panels--open (agent-workspace-agent-worktree ada)) a))
      ;; Its --panel requests find it by its name, from its worktree.
      (should (eq (agent-ui-dashboard-canvas "tests" (agent-workspace-agent-worktree ada)) a)))))

(ert-deftest agent-workspace-panels/yours-shown-as-agent-ui-shows-it ()
  "Yours, from the main checkout, opened for your session: shown as Agent UI
shows a dashboard an agent opens (beside its session, wherever you are), not
by `display-buffer' from where you are; an agent's of the crew not shown."
  (agent-workspace-test-panels
    (agent-ui-trust-project project)
    (let ((shown nil))
      (cl-letf (((symbol-function 'agent-ui-dashboard-display)
                 (lambda (canvas &rest _) (push canvas shown))))
        (let ((a (agent-workspace-test-panels--open (agent-workspace-agent-worktree ada)))
              (mine (agent-workspace-test-panels--open project)))
          (should (equal shown (list mine)))
          (should-not (get-buffer-window a t)))))))

(ert-deftest agent-workspace-panels/kept-not-looked-for-at-each-draw ()
  "An agent's panels kept: read again (its bar, at each tick), no buffer
looked through, no true name worked out; found again as one opens, the
stage's or in a pane of its own; one closed gone at once."
  (agent-workspace-test-panels
    (agent-ui-trust-project project)
    (should-not (agent-workspace-agent-panels ada))
    (let ((a (agent-workspace-test-panels--open (agent-workspace-agent-worktree ada)))
          (looked 0))
      (should (equal (agent-workspace-agent-panels ada) (list a)))
      (should-not (agent-workspace-agent-panels ken))
      (cl-letf* ((real-buffer-list (symbol-function 'buffer-list))
                 (real-file-truename (symbol-function 'file-truename))
                 ((symbol-function 'buffer-list) (lambda (&rest args) (cl-incf looked) (apply real-buffer-list args)))
                 ((symbol-function 'file-truename) (lambda (&rest args) (cl-incf looked) (apply real-file-truename args))))
        (dotimes (_ 3)
          (should (equal (agent-workspace-agent-panels ada) (list a)))
          (should-not (agent-workspace-agent-panels ken))))
      (should (= looked 0))
      ;; Opened in a pane of its own (yours, from ken's worktree): no
      ;; panels change said, found all the same.
      (let ((k (agent-ui-open-dashboard "tests" (agent-workspace-agent-worktree ken))))
        (should (equal (agent-workspace-agent-panels ken) (list k))))
      ;; Closed: gone before it's said.
      (kill-buffer a)
      (should-not (agent-workspace-agent-panels ada)))))

(ert-deftest agent-workspace-panels/trusted-as-its-project ()
  "A worktree's panels share its project's trust; its file changed on the
agent's branch is asked about again unless the project is trusted."
  (agent-workspace-test-panels
    (let ((file (expand-file-name ".agent-ui/dashboards/tests.el" (agent-workspace-agent-worktree ada))))
      (should-not (agent-ui-dashboard-trusted-p file))
      ;; Its content let run (from the main checkout): the same in the worktree.
      (agent-ui-dashboard-trust (expand-file-name ".agent-ui/dashboards/tests.el" project))
      (should (agent-ui-dashboard-trusted-p file))
      ;; Changed on ada's branch: asked again.
      (write-region "\n;; changed\n" nil file t)
      (should-not (agent-ui-dashboard-trusted-p file))
      ;; The project trusted (asked from the worktree's panel: p): the
      ;; worktree's too, and the project's root remembered.
      (agent-ui-trust-project (agent-workspace-agent-worktree ada))
      (should (agent-ui-dashboard-trusted-p file))
      (should (agent-ui-project-trusted-p project))
      (should (equal (mapcar #'car (agent-ui-trusted-projects)) (list project))))))

(ert-deftest agent-workspace-panels/closed-with-its-agent ()
  "Put to sleep or killed, an agent's panels close; a restart keeps them;
another agent's stay."
  (agent-workspace-test-panels
    (agent-ui-trust-project project)
    (let ((a (agent-workspace-test-panels--open (agent-workspace-agent-worktree ada)))
          (k (agent-workspace-test-panels--open (agent-workspace-agent-worktree ken))))
      (agent-workspace-restart ada)
      (should (buffer-live-p a))
      (agent-workspace-sleep ada)
      (should-not (buffer-live-p a))
      (should (buffer-live-p k))
      (agent-workspace-kill ken)
      (should-not (buffer-live-p k)))))

(ert-deftest agent-workspace-panels/said-as-they-open-and-close ()
  "One opened or closed: said to `agent-workspace-change-functions' (its
pane, its bar, crew.json follow it)."
  (agent-workspace-test-panels
    (agent-ui-trust-project project)
    (let* ((whats nil)
           (agent-workspace-change-functions (list (lambda (agent what) (push (cons (agent-workspace-agent-name agent) what) whats))))
           (a (agent-workspace-test-panels--open (agent-workspace-agent-worktree ada))))
      (should (member '("ada" . panels) whats))
      (setq whats nil)
      (kill-buffer a)
      (agent-workspace-test-sleep 0.05)
      (should (member '("ada" . panels) whats)))))

(provide 'agent-workspace-panels-tests)

;;; agent-workspace-panels-tests.el ends here
