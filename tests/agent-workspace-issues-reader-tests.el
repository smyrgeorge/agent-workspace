;;; agent-workspace-issues-reader-tests.el --- Tests for Agent workspace: the issue reader  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-issues-reader.el: an issue read in the stage's place.  Its
;; parts, from bd's answers: its notes split at each "NAME, DATE:", its story
;; from bd's events and its comments, the roles it went through, its acceptance
;; criteria as boxes, the links in its text, its branch found by its name,
;; its links and children, its text drawn whole.  The reader in the app (RET,
;; the list followed, n/p, l/r, its keys, bd's answers fetched):
;; agent-workspace-app-tests.el.

;;; Code:

(require 'agent-workspace-test-helper)

(defun agent-workspace-test-reader--event (type actor time &rest fields)
  "A bd history event: TYPE by ACTOR at TIME (\"10:00:00\", on 2026-12-18),
FIELDS (comment, new_value...) as keywords."
  (append (list (cons 'event_type type) (cons 'actor actor)
                (cons 'created_at (format "2026-12-18T%sZ" time)))
          (cl-loop for (key value) on fields by #'cddr
                   collect (cons (intern (substring (symbol-name key) 1)) value))))

(ert-deftest agent-workspace-issues-reader/a-label-in-its-role-s-colour ()
  "The label saying which role an issue is for, in that role's colour: one
of the theme's or one of the agent workspace's own."
  (dolist (colour '("blue" "orange"))
    (cl-letf (((symbol-function 'agent-workspace-label-role)
               (lambda (_project label) (and (equal label "build") "builder")))
              ((symbol-function 'agent-workspace--project-role)
               (lambda (_project _role) (list :colour colour))))
      (let ((chips (agent-workspace--reader-labels "/tmp/project/" '((labels . ["build" "later"])))))
        (should (equal (substring-no-properties chips) "[build · for the builders] [later]"))
        (should (equal (get-text-property 0 'face chips)
                       (list (list :foreground (face-foreground (agent-workspace-colour-face colour) nil t))
                             'bold)))
        (should (stringp (face-foreground (agent-workspace-colour-face colour) nil t)))))))

(ert-deftest agent-workspace-issues-reader/a-role-s-colour-lost-in-the-background ()
  "The chip of a role whose colour is lost in the theme's background: in one
that can be read."
  (agent-workspace-test-role-colours-seen
   (lambda (colour)
     (cl-letf (((symbol-function 'agent-workspace-label-role) (lambda (&rest _) "builder"))
               ((symbol-function 'agent-workspace--project-role) (lambda (&rest _) (list :colour colour))))
       (plist-get (car (get-text-property
                        0 'face (agent-workspace--reader-labels "/tmp/project/" '((labels . ["build"])))))
                  :foreground)))))

(ert-deftest agent-workspace-issues-reader/notes-split-at-each-name-and-date ()
  "Notes split at each paragraph starting NAME, DATE: (a time after it too),
the part before the first one's NAME and DATE nil; nothing to split, one part."
  (should (equal (agent-workspace--reader-notes-split
                  "Started.\nada, 2026-12-14: on it,\ntwo lines\nlinus 2026-12-15 03:13: merged")
                 '((nil nil "Started.")
                   ("ada" "2026-12-14" "ada, 2026-12-14: on it,\ntwo lines")
                   ("linus" "2026-12-15" "linus 2026-12-15 03:13: merged"))))
  (should (equal (agent-workspace--reader-notes-split "Just a note.") '((nil nil "Just a note."))))
  (should (equal (agent-workspace--reader-notes-split "grace, 2026-12-12: done")
                 '(("grace" "2026-12-12" "grace, 2026-12-12: done"))))
  ;; Only at a line's start.
  (should (equal (length (agent-workspace--reader-notes-split "As said by ada, 2026-12-14: no")) 1)))

(ert-deftest agent-workspace-issues-reader/notes-diff-what-an-update-added ()
  "An update's notes: what they add to those before, `rewritten' when they
don't start with them, nil when nothing."
  (should (equal (agent-workspace--reader-notes-diff nil "First.") "First."))
  (should (equal (agent-workspace--reader-notes-diff "First." "First.\nada, 2026-12-18: then") "ada, 2026-12-18: then"))
  (should (eq (agent-workspace--reader-notes-diff "First." "Other.") 'rewritten))
  (should-not (agent-workspace--reader-notes-diff "First." "First.\n"))
  (should-not (agent-workspace--reader-notes-diff "First." "")))

(ert-deftest agent-workspace-issues-reader/the-story-from-bd-s-events ()
  "Its story: filed and labelled at once, one item; claimed; an update's
words; its notes as added, split at each NAME, DATE: (the paragraph's
NAME); a rewrite said once; label changes; closed; comments by their
time; all oldest first, whatever order bd lists them in."
  (let* ((issue `((id . "r-1") (status . "closed")
                  (notes . "ada, 2026-12-18: on it\nlena, 2026-12-18: checked")
                  (comments . (((author . "lena") (text . "Looks right") (created_at . "2026-12-18T10:31:00Z"))))))
         (events (list (agent-workspace-test-reader--event "created" "lena" "10:00:00")
                       (agent-workspace-test-reader--event "label_added" "lena" "10:00:01" :comment "Added label: build")
                       (agent-workspace-test-reader--event "label_added" "lena" "10:00:02" :comment "Added label: lexer")
                       (agent-workspace-test-reader--event "claimed" "ada" "10:10:00")
                       (agent-workspace-test-reader--event "updated" "ada" "10:20:00"
                                                           :new_value "{\"notes\":\"ada, 2026-12-18: on it\"}")
                       (agent-workspace-test-reader--event
                        "updated" "ada" "10:30:00"
                        :new_value "{\"notes\":\"ada, 2026-12-18: on it\\nlena, 2026-12-18: checked\",\"priority\":1}")
                       (agent-workspace-test-reader--event "label_removed" "ada" "10:40:00" :comment "Removed label: build")
                       (agent-workspace-test-reader--event "label_added" "ada" "10:40:01" :comment "Added label: test")
                       (agent-workspace-test-reader--event "updated" "ada" "10:41:00"
                                                           :new_value "{\"status\":\"open\",\"assignee\":\"\"}")
                       (agent-workspace-test-reader--event "updated" "tom" "10:50:00"
                                                           :new_value "{\"notes\":\"Rewritten.\"}")
                       (agent-workspace-test-reader--event "closed" "tom" "11:00:00" :new_value "Done")))
         (story (agent-workspace--reader-story issue (reverse events))))
    (should (equal (mapcar (lambda (item) (list (plist-get item :who) (plist-get item :what))) story)
                   '(("lena" "filed it, labelled build, lexer")
                     ("ada" "claimed it")
                     ("ada" "note: ada, 2026-12-18: on it")
                     ("ada" "made it P1")
                     ("lena" "note: lena, 2026-12-18: checked")
                     ("lena" "comment:")
                     ("ada" "took build off")
                     ("ada" "labelled test")
                     ("ada" "gave it back")
                     ("tom" "rewrote its notes")
                     ("tom" "closed it"))))
    (should (equal (plist-get (nth 5 story) :text) "Looks right")))
  ;; Notes no event changed (set as it was filed): by their date, else as it was filed.
  (let ((story (agent-workspace--reader-story
                '((id . "r-2") (created_at . "2026-12-17T09:00:00Z") (created_by . "ada")
                  (notes . "Filed with it.\nken, 2026-12-18: later"))
                (list (agent-workspace-test-reader--event "created" "ada" "08:00:00")))))
    (should (equal (mapcar (lambda (item) (list (plist-get item :who) (plist-get item :what))) story)
                   '(("ada" "note: Filed with it.") ("ada" "filed it") ("ken" "note: ken, 2026-12-18: later"))))))

(ert-deftest agent-workspace-issues-reader/bd-failing-for-a-moment-keeps-what-it-showed ()
  "bd's answers kept as they come, bd show's issue taken out of its list;
bd failing (its database locked by another bd), what it had kept; `error'
only when it had nothing; the data before never changed."
  (let* ((data (agent-workspace--reader-answer nil :issue '(((id . "r-1") (title . "Parse")))))
         (kept (agent-workspace--reader-answer data :issue 'error)))
    (should (equal (plist-get data :issue) '((id . "r-1") (title . "Parse"))))
    (should (equal (plist-get kept :issue) '((id . "r-1") (title . "Parse"))))
    (should (eq (plist-get (agent-workspace--reader-answer nil :events 'error) :events) 'error))
    (should (eq (plist-get (agent-workspace--reader-answer '(:issue error) :issue 'error) :issue) 'error))
    (should (equal (plist-get (agent-workspace--reader-answer kept :events '(((event_type . "created")))) :events)
                   '(((event_type . "created")))))
    (should-not (plist-get kept :events))
    ;; bd show answering nothing: `error'.
    (should (eq (plist-get (agent-workspace--reader-answer nil :issue nil) :issue) 'error))))

(ert-deftest agent-workspace-issues-reader/the-roles-it-went-through ()
  "The roles it went through, from its labels' history: each once in turn,
the one it's for now ●, where its role hands it next ○, then closed; a
closed one's all ✓; a label no role has, left out; none, no line."
  (cl-letf (((symbol-function 'agent-workspace-label-role)
             (lambda (_project label)
               (cdr (assoc label '(("investigation" . "investigator") ("agent-workspace" . "maintainer")
                                   ("test" . "tester"))))))
            ((symbol-function 'agent-workspace-hands-to)
             (lambda (_project role) (and (equal role "maintainer") '("tester")))))
    (let ((events (list (agent-workspace-test-reader--event "label_added" "ada" "10:00:00"
                                                            :comment "Added label: investigation")
                        (agent-workspace-test-reader--event "label_added" "ada" "10:00:01" :comment "Added label: ui")
                        (agent-workspace-test-reader--event "label_removed" "ivy" "11:00:00"
                                                            :comment "Removed label: investigation")
                        (agent-workspace-test-reader--event "label_added" "ivy" "11:00:01"
                                                            :comment "Added label: agent-workspace"))))
      (should (equal (substring-no-properties
                      (agent-workspace--reader-trail "/p/" '((status . "in_progress") (labels "agent-workspace" "ui"))
                                                     (reverse events)))
                     "investigator ✓ ─▶ maintainer ● ─▶ tester ○ ─▶ closed ○"))
      (should (equal (substring-no-properties
                      (agent-workspace--reader-trail "/p/" '((status . "closed") (labels "agent-workspace"))
                                                     (reverse events)))
                     "investigator ✓ ─▶ maintainer ✓ ─▶ closed ✓"))
      ;; bd's history not come: its role now alone.
      (should (equal (substring-no-properties
                      (agent-workspace--reader-trail "/p/" '((status . "open") (labels "test")) 'error))
                     "tester ● ─▶ closed ○"))
      (should-not (agent-workspace--reader-trail "/p/" '((status . "open") (labels "ui")) nil)))))

(ert-deftest agent-workspace-issues-reader/acceptance-criteria-as-boxes ()
  "Its acceptance criteria's list items as boxes (those without one get
one), counted: the ticked ones done."
  (should (equal (agent-workspace--reader-tasks "Done when:\n- it lexes\n- [x] it's quick\n  * [X] nested\n1. numbered")
                 '("Done when:\n- [ ] it lexes\n- [x] it's quick\n  * [X] nested\n1. numbered" 2 . 3)))
  (should (equal (agent-workspace--reader-tasks "A sentence.") '("A sentence." 0 . 0))))

(ert-deftest agent-workspace-issues-reader/an-issue-s-branch-by-its-name ()
  "An issue's branch: TYPE/ID or TYPE/ID-WORDS, not another id's that
starts the same, nor an agent's."
  (should (agent-workspace--reader-branch-p "fix/proj-18-lexer" "proj-18"))
  (should (agent-workspace--reader-branch-p "task/proj-18" "proj-18"))
  (should-not (agent-workspace--reader-branch-p "fix/proj-180-lexer" "proj-18"))
  (should-not (agent-workspace--reader-branch-p "fix/proj-18.2-lexer" "proj-18"))
  (should-not (agent-workspace--reader-branch-p "agent/proj-18" "proj-18"))
  (should-not (agent-workspace--reader-branch-p "fix/x-proj-18" "proj-18")))

(ert-deftest agent-workspace-issues-reader/the-links-in-its-text ()
  "In its text, links: a URL (not its last full stop), an issue id of its
project's prefix (not one in a branch's name, nor another project's), a
file and its line, a commit hash (a letter and a digit in it, not part of
a longer word); one already a link kept as it is."
  (with-temp-buffer
    (insert "See https://example.com/a/b. Then proj-12 and proj-3.4, not fix/proj-12-x nor other-1.\n"
            "In lisp/look.el:214 at 3f2a1c9, not 1234567, abcdefa nor 3f2a1c9-x.\n")
    (insert (agent-workspace--reader-link "proj-99" 'issue "proj-99"))
    (agent-workspace--reader-linkify "proj-")
    (let ((links nil))
      (goto-char (point-min))
      (while (let ((match (text-property-search-forward 'agent-workspace-reader-link nil (lambda (_ value) value))))
               (when match
                 (push (list (buffer-substring-no-properties (prop-match-beginning match) (prop-match-end match))
                             (prop-match-value match))
                       links))))
      (should (equal (nreverse links)
                     '(("https://example.com/a/b" (url . "https://example.com/a/b"))
                       ("proj-12" (issue . "proj-12"))
                       ("proj-3.4" (issue . "proj-3.4"))
                       ("lisp/look.el:214" (file "lisp/look.el" . 214))
                       ("3f2a1c9" (commit . "3f2a1c9"))
                       ("proj-99" (issue . "proj-99"))))))
    (goto-char (point-min))
    (search-forward "proj-12")
    (should (memq 'link (ensure-list (get-text-property (1- (point)) 'face))))
    (should (eq (get-text-property (1- (point)) 'keymap) agent-workspace-reader-link-map))))

(ert-deftest agent-workspace-issues-reader/its-links-and-children ()
  "Its links: its parent, what blocks it and what it blocks, the related
ones, the others by their type; its children apart, those open first, in
progress before, the last closed first."
  (let ((issue '((dependencies ((id . "e-1") (dependency_type . "parent-child"))
                               ((id . "r-2") (dependency_type . "blocks"))
                               ((id . "r-3") (dependency_type . "related"))
                               ((id . "r-4") (dependency_type . "discovered-from")))))
        (dependents '(((id . "c-1") (dependency_type . "parent-child") (status . "closed") (closed_at . "2026-12-17"))
                      ((id . "c-2") (dependency_type . "parent-child") (status . "open"))
                      ((id . "c-3") (dependency_type . "parent-child") (status . "closed") (closed_at . "2026-12-18"))
                      ((id . "c-4") (dependency_type . "parent-child") (status . "in_progress"))
                      ((id . "r-5") (dependency_type . "blocks"))
                      ((id . "r-6") (dependency_type . "discovered-from")))))
    (should (equal (mapcar (lambda (link) (cons (car link) (alist-get 'id (cdr link))))
                           (agent-workspace--reader-links-of issue dependents))
                   '(("parent" . "e-1") ("blocked by" . "r-2") ("see" . "r-3") ("found from" . "r-4")
                     ("blocks" . "r-5") ("led to" . "r-6"))))
    (should (equal (mapcar (lambda (dep) (alist-get 'id dep)) (agent-workspace--reader-children dependents))
                   '("c-4" "c-2" "c-3" "c-1")))
    ;; bd not answering: none.
    (should-not (agent-workspace--reader-children 'error))))

(ert-deftest agent-workspace-issues-reader/its-header-line-the-number-alone ()
  "The header line: the issue's short number, ⟳ after it only while it's
fetched or about to be; nothing without an issue."
  (with-temp-buffer
    (cl-letf (((symbol-function 'agent-workspace--reader-prefix) (lambda (&rest _) "proj-")))
      (should-not (agent-workspace--reader-header))
      (setq-local agent-workspace--reader-id "proj-a1b"
                  agent-workspace--reader-data '(:issue ((id . "proj-a1b") (title . "The parser") (status . "open")
                                                         (issue_type . "task") (priority . 1))))
      (should (equal (substring-no-properties (agent-workspace--reader-header)) " a1b"))
      (let ((agent-workspace--reader-fetch '(:id "proj-a1b")))
        (should (equal (substring-no-properties (agent-workspace--reader-header)) " a1b  ⟳")))
      (let ((agent-workspace--reader-soon t))
        (should (equal (substring-no-properties (agent-workspace--reader-header)) " a1b  ⟳"))))))

(ert-deftest agent-workspace-issues-reader/its-title-then-its-badges-first ()
  "The text starts with the title, whole and bold, at any width, wrapped
where it's too long; then the status, the type and the priority; then the
labels."
  (cl-letf (((symbol-function 'agent-workspace--reader-prefix) (lambda (&rest _) "p-"))
            ((symbol-function 'agent-workspace-label-role) #'ignore)
            ((symbol-function 'agent-workspace--reader-holder) #'ignore)
            ((symbol-function 'agent-workspace--reader-trail) #'ignore)
            ((symbol-function 'agent-workspace--flow-missing) #'ignore)
            ((symbol-function 'agent-workspace--reader-flow-section) #'ignore)
            ((symbol-function 'agent-workspace--chain-section) #'ignore)
            ((symbol-function 'agent-workspace--reader-epic-line) #'ignore)
            ((symbol-function 'agent-workspace--reader-story-text) #'ignore))
    (let* ((issue '((id . "p-1") (title . "Keep the place of the list as it is drawn again") (status . "blocked")
                    (issue_type . "feature") (priority . 3) (labels "lexer")))
           (drawn (lambda (width)
                    (with-temp-buffer
                      (agent-workspace--reader-text "/p/" "p-1" (list :issue issue) width nil))))
           (wide (funcall drawn 80)))
      (should (string-prefix-p (concat " Keep the place of the list as it is drawn again\n"
                                       " [⊘ blocked] [f feature] [P3 low]\n [lexer]\n")
                               (substring-no-properties wide)))
      (should (eq (get-text-property 1 'face wide) 'bold))
      (should (eq (get-text-property (string-search "[⊘" wide) 'face wide) 'error))
      (should (string-prefix-p (concat " Keep the place of the list as\n it is drawn again\n"
                                       " [⊘ blocked]")
                               (substring-no-properties (funcall drawn 30)))))))

(ert-deftest agent-workspace-issues-reader/waits-for-you-at-its-step ()
  "At a step of yours, its badge says so in the warning face, whatever bd's
status; blocked by another open issue, held by an agent, or at an agent's
step, bd's status."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (cl-flet ((badge (status labels &optional blocker)
                (let ((text (agent-workspace--reader-badges
                             "/p/" `((id . "p-1") (status . ,status) (labels . ,labels)
                                     (dependencies . ,(and blocker `(((id . "p-2") (status . ,blocker)
                                                                      (dependency_type . "blocks")))))))))
                  (list (substring-no-properties text) (get-text-property 0 'face text))))
              (yours () '("[◆ waits for you, at approve]" warning)))
      (let ((at '("flow:ticket" "review" "step:approve")))
        (should (equal (badge "blocked" at) (yours)))
        (should (equal (badge "open" at) (yours)))
        (should (equal (badge "blocked" at "closed") (yours)))
        (should (equal (badge "blocked" at "open") '("[⊘ blocked]" error)))
        (should (equal (badge "in_progress" at) '("[◐ in progress]" warning)))
        (should (equal (badge "closed" at) '("[✓ closed]" success))))
      (should (equal (badge "blocked" '("flow:ticket" "build")) '("[⊘ blocked]" error))))))

(ert-deftest agent-workspace-issues-reader/an-epic-s-children-and-a-closed-one-s-reason ()
  "An epic: its children section, counted, each with its status; a closed
issue: its close reason first in its story; folded: a section's heading
alone, its summary after it; drawn in a terminal at most 80 columns wide."
  (agent-workspace-test-with-reset
    (let* ((project (file-name-as-directory (agent-workspace-test-tmp-file "reader-epic")))
           (default-directory (progn (make-directory project t) project)))
      (call-process "git" nil nil nil "init" "-q")
      (with-temp-buffer
        (agent-workspace-reader-mode)
        (setq agent-workspace--reader-project project)
        (cl-letf (((symbol-function 'agent-workspace-roles) (lambda (&rest _) nil)))
          (let* ((issue '((id . "e-1") (title . "The parser") (status . "closed") (issue_type . "epic")
                          (close_reason . "All its children done.") (closed_at . "2026-12-18T11:00:00Z")
                          (description . "Its children, together.")))
                 (dependents '(((id . "c-1") (title . "Lex it") (dependency_type . "parent-child")
                                (status . "closed") (issue_type . "task"))
                               ((id . "c-2") (title . "Parse it") (dependency_type . "parent-child")
                                (status . "open") (issue_type . "bug"))))
                 (text (substring-no-properties
                        (agent-workspace--reader-text project "e-1"
                                                      (list :issue issue :events nil :dependents dependents)
                                                      80 nil))))
            (should (string-search "▾ Children · 1 of 2 done" text))
            (should (string-match-p "○ b c-2  Parse it\n +✓ t c-1  Lex it" text))
            (should (string-match-p "▾ Story\n +✓ Closed:\n +All its children done\\." text))
            (should (<= (apply #'max (mapcar #'string-width (split-string text "\n"))) 80))
            ;; Folded: its heading, its summary.
            (setq agent-workspace--reader-folded '(description))
            (let ((text (substring-no-properties
                         (agent-workspace--reader-text project "e-1" (list :issue issue) 80 nil))))
              (should (string-search "▸ Description  Its children, together." text))
              (should-not (string-search "\n   Its children, together." text)))
            ;; Not fetched yet, bd failing: said.
            (should (string-search "Fetching e-1…" (agent-workspace--reader-text project "e-1" nil 80 nil)))
            (should (string-search "bd didn't answer: bd show e-1"
                                   (agent-workspace--reader-text project "e-1" '(:issue error) 80 nil)))))))))

(defmacro agent-workspace-test-reader--shown (sections &rest body)
  "BODY in a reader in the selected window, showing the issue p-1.
Drawn as SECTIONS, a form giving ((SECTION . TEXT)...), read at each
drawing."
  (declare (indent 1))
  `(cl-letf (((symbol-function 'agent-workspace--reader-text)
              (lambda (&rest _)
                (mapconcat (pcase-lambda (`(,section . ,text))
                             (if section (propertize text 'agent-workspace-reader-section section) text))
                           ,sections "")))
             ((symbol-function 'agent-workspace--reader-prefix) (lambda (&rest _) "p-"))
             (transient-mark-mode t))
     (with-temp-buffer
       (agent-workspace-reader-mode)
       (setq agent-workspace--reader-project "/p/" agent-workspace--reader-id "p-1")
       (save-window-excursion
         (set-window-buffer nil (current-buffer))
         (agent-workspace--reader-draw (current-buffer))
         ,@body))))

(ert-deftest agent-workspace-issues-reader/a-click-on-a-link-leaves-no-region ()
  "A click on a link, the mark left active there by its press (as Emacs's
`mouse-drag-region' and Evil's leave it): the region dropped before it's
followed.  RET on it leaves a region alone."
  (agent-workspace-test-reader--shown '((nil . "The title\n") (description . "Description\nAfter p-2.\n"))
    (let ((active nil))
      (cl-letf (((symbol-function 'agent-workspace--reader-visit)
                 (lambda (id) (push (cons id mark-active) active))))
        (goto-char (point-min))
        (search-forward "p-2")
        (goto-char (match-beginning 0))
        (push-mark (point) t t)
        (agent-workspace-reader-follow)
        (should (equal active '(("p-2" . t))))
        (should (region-active-p))
        (call-interactively (lookup-key (get-text-property (point) 'keymap) [mouse-1]) nil
                            (vector (list 'mouse-1 (list (selected-window) (point) '(0 . 0) 0))))
        (should (equal (car active) '("p-2")))
        (should-not mark-active)))))

(ert-deftest agent-workspace-issues-reader/a-region-through-a-redraw ()
  "The issue drawn again with an active region: kept, its mark on the same
line of its section, whatever grew above it, or above the first section;
its section gone, or another issue drawn, dropped, not left from the
reader's top."
  (let ((sections '((nil . "The title\n") (flow . "Flow\nbuild\n") (story . "Story\nfiled\nclaimed\n"))))
    (agent-workspace-test-reader--shown sections
      (cl-flet ((region (from to)
                  (goto-char (point-min))
                  (search-forward from)
                  (push-mark (match-beginning 0) t t)
                  (goto-char (point-min))
                  (search-forward to)
                  (set-window-point nil (point))
                  (should (region-active-p)))
                (text () (buffer-substring-no-properties (region-beginning) (region-end))))
        (region "filed" "claimed")
        (setf (alist-get 'flow sections) "Flow\nbuild\nreview\n")
        (agent-workspace--reader-draw (current-buffer))
        (should mark-active)
        (should-not deactivate-mark)
        (should (equal (text) "filed\nclaimed"))
        (region "title" "Flow")
        (agent-workspace--reader-draw (current-buffer))
        (should mark-active)
        (should (equal (text) "title\nFlow"))
        (region "review" "claimed")
        (setq sections (assq-delete-all 'flow (copy-sequence sections)))
        (agent-workspace--reader-draw (current-buffer))
        (should-not mark-active)
        (region "filed" "claimed")
        (setq agent-workspace--reader-id "p-3")
        (agent-workspace--reader-draw (current-buffer))
        (should-not mark-active)))))

(provide 'agent-workspace-issues-reader-tests)

;;; agent-workspace-issues-reader-tests.el ends here
