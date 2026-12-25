;;; agent-workspace-flow-chain-tests.el --- Tests for Agent workspace: an issue's work across flows  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-flow-chain.el: the issues tied by their flows' outcomes,
;; an investigation, its fixes and what those led to: the same tree from each
;; of them, closed ones in it, issues only linked left out, a loop of links
;; ended; read a few at a time, only while its section shows; RET on one.

;;; Code:

(require 'agent-workspace-test-helper)

(defconst agent-workspace-test-chain--issues
  '(("p-1" "closed" "flow:alert investigation" nil)
    ("p-2" "closed" "flow:ticket review step:publish" (("p-1" . "related")))
    ("p-3" "in_progress" "flow:ticket build" (("p-1" . "discovered-from") ("p-9" . "parent-child")))
    ("p-4" "blocked" "flow:ticket step:check" (("p-2" . "related")))
    ;; Linked, but by no outcome.
    ("p-5" "open" "flow:ticket build" (("p-3" . "blocks")))
    ("p-6" "open" "build" (("p-1" . "related")))
    ("p-7" "open" "flow:alert investigation" (("p-3" . "discovered-from")))
    ("p-9" "open" "flow:alert investigation" nil))
  "Issues, (ID STATUS LABELS DEPS) each, DEPS (ID . TYPE).
p-1, an investigation, led to p-2, published, and p-3; p-2 to p-4.")

(defun agent-workspace-test-chain--alist (issues id &optional type)
  "Issue ID of ISSUES as bd shows it; TYPE: as one linked, its link's."
  (pcase-let ((`(,_ ,status ,labels ,deps) (assoc id issues)))
    (append `((id . ,id) (title . ,(concat "Title of " id)) (status . ,status) (labels . ,(split-string labels))
              (issue_type . "task") (created_at . ,(format "2026-12-24T09:0%s:00Z" (substring id 2)))
              (updated_at . "2026-12-24T10:00:00Z"))
            (if type
                `((dependency_type . ,type))
              `((dependencies . ,(mapcar (pcase-lambda (`(,on . ,type)) (agent-workspace-test-chain--alist issues on type))
                                         deps)))))))

(defun agent-workspace-test-chain--bd (issues args)
  "What bd answers to ARGS, of ISSUES."
  (let ((ids (seq-filter (lambda (arg) (string-prefix-p "p-" arg)) args)))
    (pcase (car args)
      ("show" (mapcar (lambda (id) (agent-workspace-test-chain--alist issues id)) ids))
      ("dep" (cl-loop for (id _ _ deps) in issues
                      append (cl-loop for (on . type) in deps
                                      when (member on ids) collect (agent-workspace-test-chain--alist issues id type)))))))

(defmacro agent-workspace-test-chain (&rest body)
  "BODY in the project \"/p/\", bd answering from `issues'.
`asked', the commands it was given, the latest first; `failing' non-nil, it
fails; `held' non-nil, its answers wait there, a function each."
  (declare (indent 0))
  `(agent-workspace-test-flows agent-workspace-test-flows--data
     (let ((issues agent-workspace-test-chain--issues) (asked nil) (failing nil) (held nil))
       (ignore issues failing held)
       (cl-letf (((symbol-function 'agent-workspace--bd)
                  (lambda (_project args callback)
                    (push args asked)
                    (let ((answer (lambda ()
                                    (funcall callback
                                             (if failing 'error (agent-workspace-test-chain--bd issues args))))))
                      (if held (setq held (append held (list answer))) (funcall answer))
                      nil))))
         ,@body))))

(defun agent-workspace-test-chain--read (id &optional nodes wanted)
  "Issue ID's chain, read with NODES known while WANTED (always)."
  (let ((got 'none))
    (agent-workspace--chain-read "/p/" (list id) (or nodes (make-hash-table :test #'equal)) (or wanted #'always)
                                 (lambda (chain)
                                   (should (eq got 'none))
                                   (setq got chain)))
    got))

(defun agent-workspace-test-chain--tree (chain)
  "CHAIN's tree: each issue's id, how deep it is, and again if shown above."
  (mapcar (lambda (row) (append (list (plist-get row :id) (length (plist-get row :last)))
                                (and (plist-get row :again) '(again))))
          (agent-workspace--chain-tree chain)))

;; ====== THE CHAIN ======

(ert-deftest agent-workspace-flow-chain/the-same-tree-from-each ()
  "From any issue of it, the whole tree; those only linked aren't in it."
  (agent-workspace-test-chain
    (dolist (id '("p-1" "p-2" "p-3" "p-4"))
      (should (equal (agent-workspace-test-chain--tree (agent-workspace-test-chain--read id))
                     '(("p-1" 0) ("p-2" 1) ("p-4" 2) ("p-3" 1)))))
    ;; Alone: nothing led to it, nor it to anything.
    (dolist (id '("p-5" "p-7"))
      (should (equal (agent-workspace-test-chain--tree (agent-workspace-test-chain--read id)) (list (list id 0)))))
    ;; p-6, in no flow, isn't even read.
    (setq asked nil)
    (agent-workspace-test-chain--read "p-1")
    (should-not (member '("history" "p-6" "--events" "--json") asked))))

(ert-deftest agent-workspace-flow-chain/linked-but-not-by-an-outcome ()
  "Two issues whose flows an outcome joins, linked as no outcome links them:
each alone in its chain, and the other's history not even read."
  (agent-workspace-test-chain
    (dolist (links '(;; An investigation filed later, about a ticket published.
                     (nil (("p-1" . "related")))
                     (nil (("p-1" . "discovered-from")))
                     ;; A ticket that waits for an investigation.
                     ((("p-2" . "blocks")) nil)
                     ;; bd writes these on either issue, or on both.
                     ((("p-2" . "relates-to")) (("p-1" . "relates-to")))
                     ((("p-2" . "parent-child")) nil)))
      (setq issues `(("p-1" "closed" "flow:ticket review step:publish" ,(car links))
                     ("p-2" "open" "flow:alert investigation" ,(cadr links))))
      (dolist (id '("p-1" "p-2"))
        (setq asked nil)
        (should (equal (agent-workspace-test-chain--tree (agent-workspace-test-chain--read id)) (list (list id 0))))
        (should (= (seq-count (lambda (args) (equal (car args) "history")) asked) 1))))
    ;; As an outcome links them, whichever was filed first: tied.
    (dolist (type '("related" "discovered-from"))
      (setq issues `(("p-1" "open" "flow:ticket build" (("p-2" . ,type)))
                     ("p-2" "closed" "flow:alert investigation" nil)))
      (dolist (id '("p-1" "p-2"))
        (should (equal (agent-workspace-test-chain--tree (agent-workspace-test-chain--read id))
                       '(("p-2" 0) ("p-1" 1))))))))

(ert-deftest agent-workspace-flow-chain/a-loop-of-links-ends ()
  "Issues that led to each other in a ring, and one two led to: each read once."
  (agent-workspace-test-chain
    (cl-letf (((symbol-function 'agent-workspace-flows)
               (lambda (&optional _)
                 (cl-loop for (name to) in '(("a" "b") ("b" "c") ("c" "a"))
                          collect (list name :name name
                                        :jobs `(("do" :name "do" :role "builder" :outcomes (("on" flow (,to "do"))))))))))
      (setq issues '(("p-1" "closed" "flow:a build" (("p-3" . "related")))
                     ("p-2" "closed" "flow:b build" (("p-1" . "related")))
                     ("p-3" "open" "flow:c build" (("p-2" . "related")))))
      (dolist (id '("p-1" "p-2" "p-3"))
        (setq asked nil)
        (should (equal (agent-workspace-test-chain--tree (agent-workspace-test-chain--read id))
                       '(("p-1" 0) ("p-2" 1) ("p-3" 2) ("p-1" 3 again))))
        (should (= (seq-count (lambda (args) (equal (car args) "history")) asked) 3)))
      ;; Two investigations of one fix.
      (setq issues '(("p-1" "closed" "flow:a build" nil) ("p-2" "closed" "flow:a build" nil)
                     ("p-3" "open" "flow:b build" (("p-1" . "related") ("p-2" . "discovered-from")))))
      (dolist (id '("p-1" "p-2" "p-3"))
        (should (equal (agent-workspace-test-chain--tree (agent-workspace-test-chain--read id))
                       '(("p-1" 0) ("p-3" 1) ("p-2" 0) ("p-3" 1 again))))))))

(ert-deftest agent-workspace-flow-chain/read-a-few-at-once-while-wanted ()
  "Three histories at once at most, again only once an issue changed; no
command more once it isn't wanted; bd failing, said."
  (agent-workspace-test-chain
    (setq issues (append '(("p-1" "closed" "flow:alert investigation" nil))
                         (mapcar (lambda (n) (list (format "p-%d" n) "open" "flow:ticket build" '(("p-1" . "related"))))
                                 (number-sequence 2 8))))
    (let ((nodes (make-hash-table :test #'equal)) (most 0) (got nil) (wanted t))
      (cl-flet ((start () (setq got 'none held (list #'ignore))
                  (agent-workspace--chain-read "/p/" '("p-1") nodes (lambda () wanted) (lambda (chain) (setq got chain))))
                (histories () (seq-count (lambda (args) (equal (car args) "history")) asked)))
        (start)
        (pop held)
        (push #'ignore held)
        (while (cdr held)
          (setq most (max most (1- (length held))))
          (let ((answer (cadr held)))
            (setcdr held (cddr held))
            (funcall answer)))
        (should (= (length (agent-workspace--chain-tree got)) 8))
        (should (= most 3))
        (should (= (histories) 8))
        ;; Again: only the one changed.
        (setq held nil asked nil)
        (setf (nth 1 (nth 2 issues)) "in_progress")
        (should (= (length (agent-workspace--chain-tree (agent-workspace-test-chain--read "p-1" nodes))) 8))
        (should (= (histories) 1))
        ;; Not wanted any more, its first answer to come.
        (start)
        (setq asked nil wanted nil)
        (funcall (cadr held))
        (should-not got)
        (should-not asked)))
    (setq held nil failing t)
    (should (eq (agent-workspace-test-chain--read "p-1") 'error))))

;; ====== IN THE READER ======

(defmacro agent-workspace-test-chain--reader (&rest body)
  "BODY in the issue reader of \"/p/\", in the selected window, bd as above.
`read', a function: its issue ID as fetched, and drawn."
  (declare (indent 0))
  `(progn
     (skip-unless (require 'agent-workflow-jobs nil t))
     (agent-workspace-test-chain
       (cl-letf (((symbol-function 'agent-workspace-log-entries) #'ignore)
                 ((symbol-function 'agent-workspace--log-reading-p) #'ignore)
                 ((symbol-function 'agent-workspace--reader-prefix) (lambda (&rest _) "p-"))
                 ((symbol-function 'agent-workspace--reader-holder) #'ignore)
                 ((symbol-function 'agent-workspace--reader-story-text) (lambda (&rest _) "   the story")))
         (save-window-excursion
           (with-temp-buffer
             (agent-workspace-reader-mode)
             (setq agent-workspace--reader-project "/p/")
             (cl-flet ((read (id)
                         (setq agent-workspace--reader-id id
                               agent-workspace--reader-data
                               (agent-workspace--reader-flow-fetched
                                (current-buffer) "/p/" id
                                (list :issue (car (agent-workspace-test-chain--bd issues (list "show" id)))
                                      :dependents (agent-workspace-test-chain--bd issues (list "dep" id))))
                               agent-workspace--chain-due id)
                         (agent-workspace--reader-draw (current-buffer)))
                       (chain ()
                         (when-let* ((start (text-property-any (point-min) (point-max) 'agent-workspace-reader-section 'chain)))
                           (split-string (buffer-substring-no-properties
                                          start (next-single-property-change start 'agent-workspace-reader-section
                                                                             nil (point-max)))
                                         "\n" t))))
               ,@body)))))))

(ert-deftest agent-workspace-flow-chain/its-section ()
  "The tree in the reader: each issue's flow, where it is, done or not, the
one read marked; RET on a closed one reads it; none for one only linked."
  (agent-workspace-test-chain--reader
    (switch-to-buffer (current-buffer))
    (read "p-3")
    (should (equal (chain)
                   '(" ▾ Chain · 2 of 4 done"
                     "   ✓ 1  alert: done, at investigate  Title of p-1"
                     "   ├─ ✓ 2  ticket: done, at publish  Title of p-2"
                     "   │  └─ ⊘ 4  ticket: ◆ check · waits for you  Title of p-4"
                     "   └─ ◐ 3 ◂  ticket: ● build · working  Title of p-3")))
    ;; Another of it: the same tree at once.
    (setq held (list #'ignore))
    (read "p-1")
    (should (equal (seq-remove (lambda (line) (string-search "◂" line)) (cddr (chain)))
                   '("   ├─ ✓ 2  ticket: done, at publish  Title of p-2"
                     "   │  └─ ⊘ 4  ticket: ◆ check · waits for you  Title of p-4"
                     "   └─ ◐ 3  ticket: ● build · working  Title of p-3")))
    (setq held nil)
    (let ((visited nil))
      (cl-letf (((symbol-function 'agent-workspace--reader-visit) (lambda (id &rest _) (setq visited id))))
        (goto-char (point-min))
        (search-forward "├─ ✓ ")
        (agent-workspace-reader-follow))
      (should (equal visited "p-2")))
    (dolist (id '("p-5" "p-6"))
      (read id)
      (should-not (chain)))
    ;; Narrow, as below the list: each issue still a line.
    (let ((chain (gethash "p-3" agent-workspace--chain-known)))
      (dolist (row (agent-workspace--chain-tree chain))
        (should (<= (string-width (agent-workspace--chain-row chain row "p-3" "p-" 30)) 30))))))

(ert-deftest agent-workspace-flow-chain/read-only-while-shown ()
  "Nothing read in no window, nor with the section folded; opened, it is; bd
failing, said, and what was known kept."
  (agent-workspace-test-chain--reader
    (read "p-3")
    (should-not asked)
    (should (string-search "Reading" (string-join (chain))))
    (switch-to-buffer (current-buffer))
    (setq agent-workspace--reader-folded '(chain))
    (read "p-3")
    (should-not asked)
    (should (equal (chain) '(" ▸ Chain")))
    (setq agent-workspace--reader-folded nil failing t)
    (agent-workspace--reader-draw (current-buffer))
    (should asked)
    (should (string-search "bd didn't answer" (string-join (chain))))
    (setq failing nil)
    (read "p-3")
    (should (= (length (chain)) 5))
    ;; Drawn again, nothing fetched anew: not read again.
    (setq asked nil)
    (agent-workspace--reader-draw (current-buffer))
    (should-not asked)
    (setq failing t)
    (read "p-3")
    (should (= (length (chain)) 5))
    ;; Folded while it's read: it stops, and starts again once opened.
    (setq failing nil held (list #'ignore))
    (read "p-3")
    (setq agent-workspace--reader-folded '(chain) asked nil)
    (let ((answer (cadr held)))
      (setq held nil)
      (funcall answer))
    (should-not asked)
    (should (equal agent-workspace--chain-due "p-3"))))

(ert-deftest agent-workspace-flow-chain/read-from-bd ()
  "From the stand-in bd's answers, in the background."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-with-reset
      (let* ((project (file-name-as-directory (file-truename (agent-workspace-test-tmp-file "chain/read/"))))
             (default-directory project)
             (got nil))
        (make-directory ".git/info" t)
        (agent-workspace-test-stand-in-bd-init)
        (agent-workspace-test-flows agent-workspace-test-flows--data
          (dolist (labels '("flow:alert,investigation" "flow:ticket,build" "flow:ticket,build"))
            (agent-workspace-test--call "bd" "create" "--title" "One" "--labels" labels))
          (agent-workspace-test--call "bd" "close" "demo-1")
          (let* ((file (expand-file-name ".beads/stand-in.json" project))
                 (db (with-temp-buffer (insert-file-contents file) (json-parse-buffer))))
            (seq-doseq (issue (gethash "issues" db))
              (unless (equal (gethash "id" issue) "demo-1")
                (puthash "links" [(:type "related" :id "demo-1")] issue)))
            (write-region (json-serialize db) nil file nil 'silent))
          (agent-workspace--chain-read project '("demo-3") (make-hash-table :test #'equal) #'always
                                       (lambda (chain) (setq got chain)))
          (should-not got)
          (should (agent-workspace-test-wait-for (lambda () got)))
          (should (equal (agent-workspace-test-chain--tree got) '(("demo-1" 0) ("demo-2" 1) ("demo-3" 1)))))))))

(provide 'agent-workspace-flow-chain-tests)

;;; agent-workspace-flow-chain-tests.el ends here
