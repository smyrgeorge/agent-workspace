;;; agent-workspace-flow-draft-tests.el --- Tests for Agent workspace: drafted flows  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-flow-draft.el, read by Agent workflow (skipped without
;; it): a crew of starters named its starter flow; one with roles of its own
;; drafted flow files that read without a problem, what its roles' keys don't
;; say listed; an approval that's only in a role's prose put in the draft as
;; moving-to-flows.md says; issues in no flow, and a move taken back, as
;; before.

;;; Code:

(require 'agent-workspace-test-helper)

(declare-function agent-workflow-flows "ext:agent-workflow-flows")

;; ====== HELPERS ======

(defmacro agent-workspace-test-flow-draft (crew own &rest body)
  "BODY in a new project, `project', its crew an agent of each role of CREW.
OWN: the project's own role files, ((NAME KEYS [INSTRUCTIONS])...), KEYS the
lines of its front matter after its description."
  (declare (indent 2))
  `(progn
     (skip-unless (and (locate-library "agent-workflow") (locate-library "yaml")))
     (let* ((project (file-name-as-directory
                      (file-truename (make-temp-file (agent-workspace-test-tmp-file "flow-draft-") t))))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--logs (make-hash-table :test #'equal))
            (agent-workspace--roles-cache (make-hash-table :test #'equal))
            (agent-workspace--flows-cache (make-hash-table :test #'equal))
            (agent-workspace-agents-talk t))
       (agent-workspace-test--call "git" "init" "-q")
       (pcase-dolist (`(,name ,keys ,instructions) ,own)
         (agent-workspace-test-flow-draft--write
          project (format ".agent-workspace/roles/%s.md" name)
          (format "---\ndescription: does %s's part\n%s---\n%s\n" name keys (or instructions "Do it."))))
       (puthash project
                (cl-loop for role in ,crew for n from 1
                         collect (agent-workspace--make-agent :name (format "a%d" n) :role role :project project
                                                              :state 'desk))
                agent-workspace--crews)
       ,@body)))

(defun agent-workspace-test-flow-draft--write (project path text)
  "TEXT written to PROJECT's PATH."
  (let ((file (expand-file-name path project)))
    (make-directory (file-name-directory file) t)
    (write-region text nil file nil 'silent)
    file))

(defun agent-workspace-test-flow-draft--files (project)
  "Every file of PROJECT but git's."
  (seq-remove (lambda (file) (string-search "/.git/" file)) (directory-files-recursively project "")))

(defun agent-workspace-test-flow-draft--use (project draft &optional endless)
  "DRAFT's flows written to PROJECT's, then read: no problem; their jobs.
But a warning for each of the steps ENDLESS, that no path ends from.
\((NAME (JOB ROLE NEEDS OUTCOMES)...)...)."
  (pcase-dolist (`(,name . ,text) (plist-get draft :drafts))
    (agent-workspace-test-flow-draft--write project (format ".agent-workspace/flows/%s.yml" name) text))
  (should (equal (mapcar (lambda (finding) (list (plist-get finding :level) (plist-get finding :step) (plist-get finding :what)))
                         (seq-remove (lambda (finding) (eq (plist-get finding :level) 'info))
                                     (agent-workspace-flow-findings project)))
                 (mapcar (lambda (step)
                           (list 'warning step "every way from it leads round a loop, so its work never ends"))
                         endless)))
  (mapcar (lambda (flow)
            (cons (car flow)
                  (mapcar (lambda (job)
                            (list (car job) (plist-get (cdr job) :role) (plist-get (cdr job) :needs)
                                  (plist-get (cdr job) :outcomes)))
                          (plist-get (cdr flow) :jobs))))
          (agent-workspace-flows project)))

(defun agent-workspace-test-flow-draft--says (draft text)
  "Non-nil if one of DRAFT's unsettled has TEXT."
  (seq-some (lambda (said) (string-search text said)) (plist-get draft :unsettled)))

;; ====== A STARTER FLOW ======

(ert-deftest agent-workspace-flow-draft/a-starter-s ()
  "Crews of starters: the starter flows that move issues so, not a draft;
the same with the user's approval offered too.  Nothing is written."
  (pcase-dolist (`(,crew ,starters ,other)
                 '((("scribe" "builder" "reviewer") ("build") "build-with-approval moves issues between the same roles")
                   (("scribe" "builder") ("build-alone") nil)
                   (("builder" "reviewer" "investigator" "lead" "builder") ("build" "investigate")
                    "build-with-approval + investigate moves")))
    (ert-info ((format "%s" crew))
      (agent-workspace-test-flow-draft crew nil
        (let ((draft (agent-workspace-flow-draft project)))
          (should (equal (plist-get draft :starters) starters))
          (should-not (plist-get draft :drafts))
          (if other
              (should (agent-workspace-test-flow-draft--says draft other))
            (should-not (plist-get draft :unsettled)))
          (should-not (agent-workspace-test-flow-draft--files project)))))))

(ert-deftest agent-workspace-flow-draft/starters-no-flow-moves-so ()
  "Starters that no starter flow moves as they do: drafted."
  (agent-workspace-test-flow-draft '("builder" "tester" "reviewer") nil
    (let ((draft (agent-workspace-flow-draft project)))
      (should-not (plist-get draft :starters))
      (should (equal (agent-workspace-test-flow-draft--use project draft)
                     '(("build" ("build" "builder" nil (("done" . continue)))
                        ("test" "tester" ("build") (("ok" . continue) ("changes" rerun "build")))
                        ("review" "reviewer" ("test") (("ok" . end) ("changes" rerun "build")))))))
      (should (agent-workspace-test-flow-draft--says draft "builder names several roles in hands-to"))
      (should (agent-workspace-test-flow-draft--says draft "starts only at build. Is one also filed straight for test, review?")))))

;; ====== ROLES OF ITS OWN ======

(ert-deftest agent-workspace-flow-draft/roles-of-its-own ()
  "Roles of the project's: read without a problem, whatever their hand-overs;
what they don't settle said.  An agent gone home counts for nothing."
  (agent-workspace-test-flow-draft '("scout" "smith" "judge" "writer" "sorter" "smith")
      '(("scout" "labels: Look Up\nhands-to: smith\n")
        ("smith" "labels: forge, mend\nhands-to: writer, judge\n")
        ("judge" "labels: judge\nreturns-to: smith\n")
        ("writer" "labels: prose\nhands-to: judge\n")
        ("sorter" "labels: sort\nhands-to: any\n"))
    (let ((draft (agent-workspace-flow-draft project)))
      (should (equal (plist-get draft :drafts)
                     '(("scout" . "name: scout
description: Work that goes from the scout to the judge.
jobs:
  scout:
    role: scout
  forge:
    needs: scout
    role: smith
  prose:
    needs: forge
    role: writer
  judge:
    needs: prose
    role: judge
    outcomes:
      ok: end
      changes: rerun forge
"))))
      (should (equal (mapcar #'car (agent-workspace-test-flow-draft--use project draft)) '("scout")))
      (should (agent-workspace-test-flow-draft--says draft "Read the instructions of scout, smith, judge, writer, sorter,"))
      (should (agent-workspace-test-flow-draft--says draft "sorter has hands-to: any"))
      (should (agent-workspace-test-flow-draft--says draft "The draft has the first the crew has, writer, as now, and not judge."))
      ;; One there already: another name.
      (should (equal (mapcar #'car (plist-get (agent-workspace-flow-draft project) :drafts)) '("scout-2"))))
    (setf (agent-workspace-agent-state (agent-workspace-agent "a4" project)) 'home)
    (should-not (string-search "writer" (cdar (plist-get (agent-workspace-flow-draft project) :drafts))))))

(ert-deftest agent-workspace-flow-draft/ways-that-fit-no-flow ()
  "Two first steps, roles apart, a round, a return to no step before, none
of its roles in the crew, any alone: each read without a problem, and said.
The round, that nothing ends, with a warning too."
  (pcase-dolist
      (`(,own ,flows ,said ,endless)
       '(((("a" "labels: a\nhands-to: c\n") ("b" "labels: b\nhands-to: c\n") ("c" "labels: c\n"))
          (("a" ("a" "a" nil (("done" . continue))) ("b" "b" nil (("done" . continue)))
            ("c" "c" ("a" "b") (("done" . continue)))))
          "starts only at a, b")
         ((("a" "labels: a\n") ("b" "labels: b\n"))
          (("a" ("a" "a" nil (("done" . continue)))) ("b" ("b" "b" nil (("done" . continue)))))
          "Read the instructions of a, b,")
         ((("a" "labels: a\nhands-to: b\n") ("b" "labels: b\nhands-to: a\n"))
          (("a" ("a" "a" nil (("done" . continue))) ("b" "b" ("a") (("done" rerun "a")))))
          "b hands to a, which comes before it" ("a" "b"))
         ((("a" "labels: a\nreturns-to: b\nhands-to: b\n") ("b" "labels: b\n"))
          (("a" ("a" "a" nil (("done" . continue))) ("b" "b" ("a") (("done" . continue)))))
          "a has returns-to: b, which isn't before it")
         ((("a" "labels: a\nhands-to: tester\n"))
          (("a" ("a" "a" nil (("done" . continue)))))
          "a hands to tester, which the crew doesn't have")
         ((("a" "labels: same\nhands-to: any\n"))
          (("same" ("same" "a" nil (("done" . continue)))))
          "In the draft, the issue closes at its step.")
         ((("a" "labels: same\nhands-to: b\n") ("b" "labels: same\n"))
          (("same" ("same" "a" nil (("done" . continue))) ("b" "b" ("same") (("done" . continue)))))
          "starts only at same")))
    (ert-info (said)
      (agent-workspace-test-flow-draft (mapcar #'car own) own
        (let ((draft (agent-workspace-flow-draft project)))
          (should (equal (agent-workspace-test-flow-draft--use project draft endless) flows))
          (should (agent-workspace-test-flow-draft--says draft said)))))))

(ert-deftest agent-workspace-flow-draft/refused ()
  "No agent of a role that takes issues, or no Agent workflow: said."
  (agent-workspace-test-flow-draft '("scribe" "lead") nil
    (should (string-search "no agent whose role takes issues"
                           (cadr (should-error (agent-workspace-flow-draft project) :type 'user-error))))
    (cl-letf (((symbol-function 'agent-workspace--flows-reader-p) #'ignore))
      (should (string-search "isn't installed"
                             (cadr (should-error (agent-workspace-flow-draft project) :type 'user-error)))))))

;; ====== THE MOVE ======

(defconst agent-workspace-test-flow-draft--asks
  '(("builder" "labels: build\nhands-to: reviewer\n" "Build it.")
    ("reviewer" "labels: review\nreturns-to: builder\n"
     "Review the branch. Good: ask the user, and merge it only once they approve."))
  "Two roles whose user's approval is only in their instructions.")

(ert-deftest agent-workspace-flow-draft/an-approval-in-prose ()
  "The user's approval only in the reviewer's instructions: the draft says to
read them, and names the starter flows that move so.  Its step added, as
moving-to-flows.md says, the reviewer is told to ask before it merges."
  (agent-workspace-test-flow-draft '("builder" "reviewer") agent-workspace-test-flow-draft--asks
    (let ((draft (agent-workspace-flow-draft project)))
      (should-not (plist-get draft :starters))
      (should (agent-workspace-test-flow-draft--says
               draft "where the user approves, picks or merges. Read the instructions of builder, reviewer,"))
      (should (agent-workspace-test-flow-draft--says draft "these starter flows do: build, or build-with-approval. But builder, reviewer"))
      (setf (cdar (plist-get draft :drafts))
            (concat (string-replace "ok: end" "ok: continue" (cdar (plist-get draft :drafts)))
                    "  approve:\n    needs: review\n    role: user\n    outcomes:\n      approved: continue\n"
                    "      changes: rerun build\n  merge:\n    needs: approve\n    role: reviewer\n"))
      (agent-workspace-test-flow-draft--use project draft)
      (let ((told (agent-workspace--flow-told
                   (agent-workspace-agent "a2" project)
                   '(:id "p-1" :status in_progress :type "task" :labels ("review" "flow:build" "step:review")) nil)))
        (should (string-search "\n- ok: on to approve, the user's step, the issue still yours" told))
        (should (string-search "\n- approved: on to merge, yours too" told))))))

(ert-deftest agent-workspace-flow-draft/moved-and-taken-back ()
  "An issue in no flow, in progress or not: told the same before the move,
once there, and once its files are gone; one with a flow: label left on it
too, once they are."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-flow-draft '("builder" "reviewer") agent-workspace-test-flow-draft--asks
      (agent-workspace-test-stand-in-bd-init)
      (agent-workspace-test--call "bd" "create" "--title" "Old" "--labels" "build")
      (agent-workspace-test--call "bd" "create" "--title" "New" "--labels" "build,flow:build")
      (let* ((ken (agent-workspace-agent "a1" project))
             (told (lambda (id) (agent-workspace--issue-prompt-to ken id)))
             (rules (lambda () (agent-workspace--handover-context ken)))
             (before (list (funcall told "demo-1") (funcall told "demo-2") (funcall rules))))
        (agent-workspace-test-flow-draft--use project (agent-workspace-flow-draft project))
        (should (equal (funcall told "demo-1") (car before)))
        (should (string-prefix-p (nth 2 before) (funcall rules)))
        (should (string-search "build, your step now" (funcall told "demo-2")))
        (agent-workspace-test--call "bd" "update" "demo-1" "--claim")
        (should (equal (funcall told "demo-1") (car before)))
        (delete-directory (expand-file-name ".agent-workspace/flows" project) t)
        (should (equal (list (funcall told "demo-1") (funcall told "demo-2") (funcall rules)) before))
        (should-not (agent-workspace--flow-missing
                     project '(:id "demo-2" :status open :type "task" :labels ("build" "flow:build"))))
        (should (equal (agent-workspace--issue-role project '("build" "flow:build")) "builder"))))))

(provide 'agent-workspace-flow-draft-tests)

;;; agent-workspace-flow-draft-tests.el ends here
