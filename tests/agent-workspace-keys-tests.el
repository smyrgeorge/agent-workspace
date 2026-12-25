;;; agent-workspace-keys-tests.el --- Tests for Agent workspace: keys  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-keys.el: a view's keys as bindings to add Vim's states
;; from (`agent-workspace-keymap-bindings'): its own and a prefix's, not its
;; parent's, nor what evil keeps in the map (its states' maps), so binding
;; them in evil's states again, each time the keys are bound (a reinstall, a
;; reload), binds the same keys, not a state deeper each time.

;;; Code:

(require 'agent-workspace-test-helper)

(defun agent-workspace-test-keys--bind-in-states (map)
  "MAP's bindings bound in its normal and motion states, as evil does:
in a map of each state's own, in MAP under <normal-state>, <motion-state>
\(`evil-define-key*' over `agent-workspace-keymap-bindings', evil not
needed)."
  (pcase-dolist (`(,keys . ,command) (agent-workspace-keymap-bindings map))
    (dolist (state '(normal-state motion-state))
      (let ((aux (lookup-key map (vector state))))
        (unless (keymapp aux)
          (setq aux (make-sparse-keymap))
          (define-key map (vector state) aux))
        (define-key aux keys command)))))

(ert-deftest agent-workspace-keys/a-view-s-bindings ()
  "A view's bindings: its own over the app's, once each, a prefix's keys
too (gr); not its parent's (`special-mode-map')."
  (let* ((map (let ((map (copy-keymap agent-workspace-branches-mode-map)))
                ;; As the mode sets it once it runs.
                (set-keymap-parent map special-mode-map)
                map))
         (bindings (agent-workspace-keymap-bindings map)))
    (should (equal (assoc [?q] bindings) '([?q] . agent-workspace-branches-quit)))
    (should (equal (assoc [?g ?r] bindings) '([?g ?r] . agent-workspace-branches-refresh)))
    (should (equal (assoc [?c] bindings) '([?c] . agent-workspace-new-here)))
    (should (equal (assoc [?g ?f] bindings) '([?g ?f] . agent-workspace-add-flow-here)))
    (should (= (seq-count (lambda (binding) (equal (car binding) [?q])) bindings) 1))
    ;; Each one the map's.
    (pcase-dolist (`(,keys . ,command) bindings)
      (should (eq (lookup-key map keys) command)))
    ;; special-mode's <, its parent's: not there.
    (should (eq (lookup-key map "<") #'beginning-of-buffer))
    (should-not (rassq #'beginning-of-buffer bindings))))

(ert-deftest agent-workspace-keys/evil-s-states-left-out ()
  "Evil's states' maps in a view's map aren't its bindings: bound in evil's
states again each time, the same keys, not a state deeper each time (the
maps nested till ? and reloading the keys took minutes)."
  (let* ((map (copy-keymap agent-workspace-issues-mode-map))
         (bindings (agent-workspace-keymap-bindings map)))
    (dotimes (_ 3)
      (agent-workspace-test-keys--bind-in-states map)
      (should (equal (agent-workspace-keymap-bindings map) bindings)))
    (should (eq (lookup-key map [normal-state ?j]) #'agent-workspace-issue-next))
    (should (eq (lookup-key map [motion-state ?g ?r]) #'agent-workspace-issues-refresh))
    (should-not (lookup-key map [normal-state normal-state]))
    (should-not (lookup-key map [normal-state motion-state]))))

;;; agent-workspace-keys-tests.el ends here
