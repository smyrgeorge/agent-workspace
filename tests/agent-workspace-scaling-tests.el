;;; agent-workspace-scaling-tests.el --- Tests for Agent workspace: scaling  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-scaling.el: the options a crew is scaled with.  Off and
;; the defaults with no file; crew.json's settings, yours over the
;; committed one's over the Emacs settings, key by key, the switch too, read
;; again with the file; each mistake said with its file, the next layer's
;; value instead; an older scaling.json said, not read.  The options kept as
;; a crew is saved, and the mistakes said as it's read:
;; agent-workspace-saved-tests.el.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defconst agent-workspace-test-scaling--defaults
  '(:enabled nil :add-after-minutes 10 :down-to-one-after-minutes 15 :down-to-zero-after-minutes 60
    :max-per-role 3 :max-agents 8 :max-test-suites 2 :exclude-roles nil :roles nil)
  "The options with no file, no switch and no setting of yours.")

(defmacro agent-workspace-test-scaling (&rest body)
  "BODY with `project', a new folder, nothing of it read yet.
The warnings shown are in `said', the last first."
  (declare (indent 0))
  `(let ((project (file-name-as-directory
                   (file-truename (make-temp-file (expand-file-name "scaling" agent-workspace-test-tmp) t))))
         (agent-workspace--crew-settings (make-hash-table :test #'equal))
         (agent-workspace--crew-project-settings (make-hash-table :test #'equal))
         (agent-workspace--scaling-said (make-hash-table :test #'equal))
         (said nil))
     (cl-letf (((symbol-function 'display-warning) (lambda (_ message &rest _) (push message said))))
       ,@body)))

(defun agent-workspace-test-scaling--write (project file text)
  "PROJECT's FILE now TEXT."
  (let ((file (expand-file-name file project)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert text))))

(defun agent-workspace-test-scaling--files (project mine ours)
  "PROJECT's crew.json's scaling now MINE, its committed one's OURS.
JSON text each, nil: no such file.  Both read again, as gR does."
  (pcase-dolist (`(,file . ,scaling) `((,agent-workspace-crew-file . ,mine)
                                       (,agent-workspace-project-crew-file . ,ours)))
    (if scaling
        (agent-workspace-test-scaling--write
         project file (format "{\"agents\": [], \"settings\": {\"scaling\": %s}}" scaling))
      (delete-file (expand-file-name file project))))
  (agent-workspace--crew-settings-load project (car (agent-workspace-crew-read project))))

(defun agent-workspace-test-scaling--with (&rest options)
  "The defaults, with OPTIONS (a plist) instead."
  (let ((all (copy-sequence agent-workspace-test-scaling--defaults)))
    (cl-loop for (key value) on options by #'cddr do (setq all (plist-put all key value)))
    all))

;; ====== THE TESTS ======

(ert-deftest agent-workspace-scaling/off-by-default ()
  "No file, no switch: off, the defaults, nothing said."
  (agent-workspace-test-scaling
    (should (equal (agent-workspace-scaling-options project) agent-workspace-test-scaling--defaults))
    (agent-workspace-test-scaling--files project "{}" "{}")
    (should (equal (agent-workspace-scaling-options project) agent-workspace-test-scaling--defaults))
    (should-not said)))

(ert-deftest agent-workspace-scaling/the-switch ()
  "crew.json's switch: yours over the committed one, false too; a wrong
one said with its file, the next one's instead."
  (pcase-dolist (`(,mine ,ours ,on ,problems)
                 '((nil nil nil nil)
                   ("{\"enabled\": true}" nil t nil)
                   (nil "{\"enabled\": true}" t nil)
                   ("{\"enabled\": false}" "{\"enabled\": true}" nil nil)
                   ("{\"enabled\": true}" "{\"enabled\": false}" t nil)
                   ("{}" "{\"enabled\": true}" t nil)
                   ("{\"enabled\": \"no\"}" "{\"enabled\": true}" t
                    ("crew.json: its settings' scaling: enabled \"no\" isn't true or false: ignored"))
                   ("{\"enabled\": null}" nil nil
                    ("crew.json: its settings' scaling: enabled null isn't true or false: ignored"))
                   ("{\"enabled\": true}" "{\"enabled\": 1}" t
                    (".agent-workspace/crew.json: its settings' scaling: enabled 1 isn't true or false: ignored"))))
    (agent-workspace-test-scaling
      (agent-workspace-test-scaling--files project mine ours)
      (should (equal (agent-workspace-scaling-options project)
                     (agent-workspace-test-scaling--with :enabled on)))
      (should (equal (reverse said) problems)))))

(ert-deftest agent-workspace-scaling/the-layers ()
  "Your crew.json's over the committed one's over the Emacs settings, key by
key: roles role by role, exclude_roles whole.  An edit holds once read."
  (agent-workspace-test-scaling
    (let ((agent-workspace-scaling-max-agents 12)
          (agent-workspace-scaling-max-per-role 5)
          ;; Every project's: a role this one hasn't got is no mistake.
          (agent-workspace-scaling-exclude-roles '("nobody"))
          (agent-workspace-scaling-roles '(("reviewer" :max 4) ("builder" :max 6) ("lead" :max 1))))
      (cl-flet ((options () (agent-workspace-scaling-options project))
                (files (mine ours) (agent-workspace-test-scaling--files project mine ours)))
        (should (equal (options)
                       (agent-workspace-test-scaling--with
                        :max-agents 12 :max-per-role 5 :exclude-roles '("nobody")
                        :roles '(("reviewer" :max 4) ("builder" :max 6) ("lead" :max 1)))))
        (files "{\"max_agents\": 3, \"exclude_roles\": [], \"roles\": {\"reviewer\": {\"max\": 1}}}"
               "{\"enabled\": true, \"add_after_minutes\": 0.5, \"max_agents\": 4, \"exclude_roles\": [\"builder\"],
 \"roles\": {\"reviewer\": {\"max\": 2}, \"builder\": {\"max\": 3}}}")
        (should (equal (options)
                       (agent-workspace-test-scaling--with
                        :enabled t :add-after-minutes 0.5 :max-agents 3 :max-per-role 5
                        :roles '(("reviewer" :max 1) ("builder" :max 3) ("lead" :max 1)))))
        ;; Every key, in either file.
        (let ((all "{\"add_after_minutes\": 1, \"down_to_one_after_minutes\": 2, \"down_to_zero_after_minutes\": 3,
 \"max_per_role\": 4, \"max_agents\": 5, \"max_test_suites\": 6, \"exclude_roles\": [\"builder\"], \"roles\": {}}")
              (read '(:enabled nil :add-after-minutes 1 :down-to-one-after-minutes 2
                      :down-to-zero-after-minutes 3 :max-per-role 4 :max-agents 5 :max-test-suites 6
                      :exclude-roles ("builder")
                      :roles (("reviewer" :max 4) ("builder" :max 6) ("lead" :max 1)))))
          (files all nil)
          (should (equal (options) read))
          (files nil all)
          (should (equal (options) read))
          ;; Edited, not read yet; then read.
          (agent-workspace-test-scaling--write project agent-workspace-project-crew-file "{\"agents\": []}")
          (should (equal (options) read)))
        (files nil "{\"max_agents\": 7}")
        (should (equal (plist-get (options) :max-agents) 7))
        (should-not said)))))

(ert-deftest agent-workspace-scaling/mistakes-said ()
  "Each mistake said with the file it's in, the next layer's value instead,
what's right in the file kept; said once, until mended."
  (cl-letf (((symbol-function 'agent-workspace-roles)
             (lambda (&rest _) '(("builder" :name "builder") ("reviewer" :name "reviewer")))))
    (dolist (mine '(t nil))
      (agent-workspace-test-scaling
        (let ((agent-workspace-scaling-max-agents 12)
              (agent-workspace-scaling-roles '(("reviewer" :max 4)))
              (prefix (concat (if mine "crew.json" ".agent-workspace/crew.json") ": its settings' scaling: "))
              (wrong "{\"max_agents\": \"8\", \"max_per_role\": 0, \"add_after_minutes\": -1, \"max_test_suites\": 1.5,
 \"down_to_one_after_minutes\": null, \"max_agent\": 4, \"down_to_zero_after_minutes\": 90,
 \"exclude_roles\": [\"designer\", \"builder\"],
 \"roles\": {\"tester\": {\"max\": 2}, \"reviewer\": {\"max\": 0, \"min\": 1}, \"builder\": 3}}"))
          (cl-flet ((options () (agent-workspace-scaling-options project))
                    (file (text) (agent-workspace-test-scaling--files project (and mine text) (and (not mine) text)))
                    (whats () (prog1 (mapcar (lambda (message)
                                               (should (string-prefix-p prefix message))
                                               (substring message (length prefix)))
                                             (reverse said))
                                (setq said nil))))
            (file wrong)
            (should (equal (options)
                           (agent-workspace-test-scaling--with
                            :max-agents 12 :down-to-zero-after-minutes 90 :exclude-roles '("builder")
                            :roles '(("reviewer" :max 4)))))
            (should (equal (whats)
                           '("max_agents \"8\" isn't a whole number above 0: ignored"
                             "max_per_role 0 isn't a whole number above 0: ignored"
                             "add_after_minutes -1 isn't a number of minutes, 0 or more: ignored"
                             "max_test_suites 1.5 isn't a whole number above 0: ignored"
                             "down_to_one_after_minutes null isn't a number of minutes, 0 or more: ignored"
                             "unknown key \"max_agent\": ignored"
                             "exclude_roles \"designer\": no such role (builder, reviewer): ignored"
                             "roles \"tester\": no such role (builder, reviewer): ignored"
                             "roles' reviewer: unknown key \"min\": ignored"
                             "roles' reviewer's max 0 isn't a whole number above 0: ignored"
                             "roles' builder 3 isn't an object, {\"max\": 2}: ignored")))
            ;; Once; mended, then wrong again: again.
            (options)
            (should-not (whats))
            (file "{\"exclude_roles\": \"builder\", \"roles\": [\"builder\"]}")
            (should (equal (options)
                           (agent-workspace-test-scaling--with :max-agents 12 :roles '(("reviewer" :max 4)))))
            (should (equal (whats)
                           '("exclude_roles \"builder\" isn't a list of roles' names: ignored"
                             "roles [\"builder\"] isn't a limit for each role, {\"reviewer\": {\"max\": 2}}: ignored")))
            (file wrong)
            (options)
            (should (= (length (whats)) 11))))))
    ;; Yours wrong: the committed one's, whose own mistake is said too.
    (agent-workspace-test-scaling
      (agent-workspace-test-scaling--files
       project "{\"max_agents\": 0, \"roles\": {\"reviewer\": {\"max\": \"1\"}}}"
       "{\"max_agents\": 4, \"max_agent\": 5, \"roles\": {\"reviewer\": {\"max\": 2}}}")
      (should (equal (agent-workspace-scaling-options project)
                     (agent-workspace-test-scaling--with :max-agents 4 :roles '(("reviewer" :max 2)))))
      (should (equal (reverse said)
                     '("crew.json: its settings' scaling: max_agents 0 isn't a whole number above 0: ignored"
                       "crew.json: its settings' scaling: roles' reviewer's max \"1\" isn't a whole number above 0: ignored"
                       ".agent-workspace/crew.json: its settings' scaling: unknown key \"max_agent\": ignored"))))))

(ert-deftest agent-workspace-scaling/an-older-file ()
  "A project's scaling.json, where the options were: not read, said once."
  (agent-workspace-test-scaling
    (agent-workspace-test-scaling--write project ".agent-workspace/scaling.json"
                                         "{\"max_agents\": 4, \"max_agent\": \"wrong\"}")
    (dotimes (_ 2)
      (should (equal (agent-workspace-scaling-options project) agent-workspace-test-scaling--defaults)))
    (should (equal said '(".agent-workspace/scaling.json isn't read any more: move its options to .agent-workspace/crew.json, in its settings' scaling, then delete it")))))

(ert-deftest agent-workspace-scaling/wrong-settings-said ()
  "A wrong Emacs setting: said by its name, its default instead."
  (agent-workspace-test-scaling
    (let ((agent-workspace-scaling-max-agents "8")
          (agent-workspace-scaling-exclude-roles "designer")
          (agent-workspace-scaling-roles '(("reviewer" . 2))))
      (should (equal (agent-workspace-scaling-options project) agent-workspace-test-scaling--defaults))
      (should (equal (reverse said)
                     '("agent-workspace-scaling-max-agents: \"8\" isn't a whole number above 0: its default instead"
                       "agent-workspace-scaling-exclude-roles: \"designer\" isn't a list of roles' names: its default instead"
                       "agent-workspace-scaling-roles: ((\"reviewer\" . 2)) isn't a limit for each role, {\"reviewer\": {\"max\": 2}}: its default instead"))))))

(ert-deftest agent-workspace-scaling/the-options-types ()
  "Each default is right for its option, and its option documented."
  (let ((docs (with-temp-buffer
                (insert-file-contents (expand-file-name "docs/customization.md" agent-workspace--directory))
                (buffer-string))))
    (pcase-dolist (`(,_ ,variable ,type) agent-workspace--scaling-keys)
      (should (agent-workspace--scaling-right-p type (eval (car (get variable 'standard-value)) t)))
      (should (string-search (format "`%s`" variable) docs)))))

(provide 'agent-workspace-scaling-tests)

;;; agent-workspace-scaling-tests.el ends here
