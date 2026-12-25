;;; agent-workspace-flows.el --- The flows a project's issues move through  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yorgos S.

;; Author: Yorgos S.  <https://github.com/smyrgeorge>
;; Assisted-by: Claude:claude-opus-5-6
;; URL: https://github.com/smyrgeorge/agent-workspace

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Which flow each issue is in, the step it's at, and what comes next.
;;
;; A flow says how a kind of issue moves between the roles, step by step: a
;; file, NAME.yml, in the project's .agent-workspace/flows/, in the format
;; of Agent workflow (https://github.com/smyrgeorge/agent-workflow), which
;; reads and checks it (`agent-workflow-flows').  Without that package, or
;; without the folder, a project has no flows and nothing here changes how
;; its crew works.  Nothing runs a flow: the agents take their issues as
;; ever, and it says where one goes.  Some ship with the package, to add to a
;; project (flow-starters.el).
;;
;; Whoever files an issue asks which labels it gets, and its status, at each
;; step where one may start (`agent-workspace-flow-starts'; from a shell,
;; bin/agent-workspace flows).  One filed without its flow is marked in the
;; issue list and the reader (`agent-workspace--flow-missing'), no more.
;;
;; An issue's labels say where it is: flow:NAME its flow, step:JOB its
;; step; without a step:, the flow's one step of its role.  Its role has
;; several there: the first that follows from its last step, a guess.  A
;; flow: or step: label naming none there is, or several of a kind: a
;; problem, the issue drawn as in no flow.  One whose file has errors
;; (`agent-workspace--flow-broken'), left out of the flows: a problem too.
;; But the flow's steps, one of yours before a merge say, aren't lost
;; silently: its agent asks you before it does anything with the issue.
;;
;; Its steps so far come from bd's history of its labels, status and
;; assignee: one each time it came to a step, its round counted.  A step that
;; reruns itself changes none of them: a note in words of its own does it
;; (`agent-workspace--flow-again-words').  bd lists what one command did as
;; several events of one second, in any order: what one actor did at once is
;; one change.  Moved otherwise than an outcome of its step says, it's off its
;; flow's path: said, never refused.  An issue in no flow has steps too, by
;; its roles alone, its next by hands-to.
;;
;; What a step cost is its agent's usage in the crew's log (log.el).  A turn
;; ends, its usage logged, after its agent handed the issue on: it goes to
;; that agent's last step, not to the one the issue is at by then.
;;
;; The flows are checked together too, as one graph, where their outcomes
;; lead within a flow and across them: a step no outcome leads to, or one
;; whose every way goes round a loop, is a warning; a flow connected to no
;; other, information, which is no problem of it.  All of it, with the
;; files' own problems: `agent-workspace-flow-findings'.
;;
;; `agent-workspace-issue-flow' works it out from what it's given;
;; `agent-workspace-issue-flow-read' asks bd for that, in the background.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--bd "agent-workspace-issues")
(declare-function agent-workspace--issue "agent-workspace-issues")
(declare-function agent-workspace--issue-role "agent-workspace-issues")
(declare-function agent-workspace-flow-part-runs "agent-workspace-flow-parts")
(declare-function agent-workspace--flow-parts-put "agent-workspace-flow-parts")
(declare-function agent-workspace--flow-step-labels "agent-workspace-flow-prompt")
(declare-function agent-workspace--flow-step-status "agent-workspace-flow-prompt")
(declare-function agent-workspace--log-names "agent-workspace-log")
(declare-function agent-workspace--log-reading-p "agent-workspace-log")
(declare-function agent-workspace-hands-to "agent-workspace-handover")
(declare-function agent-workspace-log-entries "agent-workspace-log")
(declare-function agent-workspace--reader-by-time "agent-workspace-reader")
(declare-function agent-workspace--reader-notes-diff "agent-workspace-reader")
(declare-function agent-workspace--reader-time "agent-workspace-reader")
(declare-function agent-workspace--role-labels "agent-workspace-handover")
(declare-function agent-workspace-roles "agent-workspace-roles")
(defvar agent-workspace--roles-checked)
(defvar agent-workspace--roles-fresh)
(defvar agent-workspace--roles-quiet)

;; Agent workflow's, when it's installed.
(declare-function agent-workflow-flows "ext:agent-workflow-flows")
(defvar agent-workflow-directory)
(defvar agent-workflow-local-directory)

;; ====== VARIABLES ======

(defvar agent-workspace-flows-directory ".agent-workspace/flows/"
  "Where a project's flow files are, in its main checkout.")

(defvar agent-workspace--flows-cache (make-hash-table :test #'equal)
  "A project's flows, as last read, a list each.
\(STAMP (FLOWS . PROBLEMS) TIME FINDINGS), by project.  STAMP: its roles as
read then, and its flow and workflow files with their modification times.
TIME: when they were last checked.  FINDINGS: as the function
`agent-workspace-flow-findings' gives them.")

(defconst agent-workspace--flow-at-once 2
  "The seconds between two events of one change of an issue, at most.")

;; ====== A PROJECT'S FLOWS ======

(defun agent-workspace--flow-files (directory)
  "DIRECTORY's YAML files, each with when it was modified; nil if none."
  (when (file-directory-p directory)
    (mapcar (lambda (file) (cons file (file-attribute-modification-time (file-attributes file))))
            (directory-files directory t "\\`[^.].*\\.ya?ml\\'"))))

(defun agent-workspace--flows-reader-p ()
  "Non-nil if Agent workflow is there, and reads flow files.
Asked only when there's a flow file to read, or a crew's to check: its
entry file is loaded for that."
  (and (require 'agent-workflow nil t)
       ;; One from before it read flows: no.
       (fboundp 'agent-workflow-flows)))

(defun agent-workspace--flow-job-line (file job &optional key)
  "The line of the flow FILE where JOB is, or its KEY (\"role\").
JOB's own when KEY isn't on a line of its own (build: {role: builder}); 1
if not even JOB is found."
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8)
          (case-fold-search nil)
          (found 1))
      (insert-file-contents file)
      (cl-flet ((enter (key end)
                  ;; On to KEY's line, among the first keys before END: those
                  ;; as indented as the first, not a key of theirs.
                  (when (re-search-forward "^\\( *\\)[^ #\r\n]" end t)
                    (let ((indent (match-string 1)))
                      (beginning-of-line)
                      (when (re-search-forward (format "^%s[\"']?%s[\"']?[ ]*:" indent (regexp-quote key)) end t)
                        (setq found (line-number-at-pos))
                        (forward-line)
                        ;; Where its own keys end.
                        (save-excursion
                          (if (re-search-forward (format "^ \\{0,%d\\}[^ #\r\n]" (length indent)) end t)
                              (line-beginning-position)
                            (or end (point-max)))))))))
        (when-let* ((jobs (enter "jobs" nil))
                    (end (progn (setq found 1) (enter job jobs))))
          (when key
            (enter key end))))
      found)))

(defun agent-workspace--flow-line-job (file line)
  "The job of the flow FILE that LINE is in, its name; nil if in none.
Of a job on lines 3 to 5, for each of them; nil for the description's."
  (when (file-readable-p file)
    (with-temp-buffer
      (let ((coding-system-for-read 'utf-8)
            (case-fold-search nil)
            (job nil))
        (insert-file-contents file)
        (when (re-search-forward "^[\"']?jobs[\"']?[ ]*:" nil t)
          (forward-line)
          (let ((end (save-excursion (if (re-search-forward "^[^ #\r\n]" nil t) (line-beginning-position) (point-max)))))
            (when (and (<= line (line-number-at-pos (max (point-min) (1- end))))
                       (re-search-forward "^\\( *\\)[^ #\r\n]" end t))
              (let ((name (format "^%s[\"']?\\([^] :\"'#{}[]+\\)[\"']?[ ]*:" (match-string 1))))
                (beginning-of-line)
                (while (and (re-search-forward name end t) (<= (line-number-at-pos) line))
                  (setq job (match-string-no-properties 1)))))))
        job))))

(defun agent-workspace--flow-problem (level file line what)
  "WHAT is wrong at FILE's LINE, a problem as `agent-workflow-flows' gives one.
LEVEL: error, warning, or info, which is no problem: found all the same."
  (list level (format "%s:%d: %s" (abbreviate-file-name file) line what) file line what))

(defun agent-workspace--flows-unlabelled (flows roles)
  "The steps of FLOWS whose role, one of ROLES, has no labels: a warning each.
As `agent-workflow-flows' gives its problems.  Agents take issues by their
role's labels: one handed on to such a step waits there for good."
  (cl-loop for (_ . flow) in flows
           for file = (plist-get flow :file)
           append (cl-loop for (job . spec) in (plist-get flow :jobs)
                           for role = (plist-get spec :role)
                           when (and role (not (equal role "user"))
                                     (not (plist-get (cdr (assoc role roles)) :labels)))
                           collect (agent-workspace--flow-problem
                                    'warning file (agent-workspace--flow-job-line file job "role")
                                    (format "step %s: its role, %s, has no labels, so no agent takes an issue there"
                                            job role)))))

(defun agent-workspace--flows-read (project)
  "PROJECT's flows and their problems, read again if a file changed.
\(FLOWS . PROBLEMS), as `agent-workflow-flows' gives them, checked against
PROJECT's roles, and a warning for each step whose role has no labels
\(`agent-workspace--flows-unlabelled'), and for each their graph has
\(`agent-workspace--flows-graph-problems'); nil without flow files, or
without Agent workflow, which is loaded only for a project that has some.
New problems are shown as warnings.  While lines are drawn, checked once
a second at most (`agent-workspace--roles-checked')."
  (let ((cached (gethash (or project "") agent-workspace--flows-cache)))
    (if (and cached agent-workspace--roles-checked
             (< (- (float-time) (nth 2 cached)) agent-workspace--roles-fresh))
        (nth 1 cached)
      (when-let* ((project)
                  (directory (expand-file-name agent-workspace-flows-directory project))
                  (files (agent-workspace--flow-files directory))
                  ((agent-workspace--flows-reader-p)))
        (let* ((roles (agent-workspace-roles project))
               (stamp (list files
                            (mapcar (lambda (folder)
                                      (agent-workspace--flow-files
                                       (expand-file-name "workflows" (expand-file-name folder project))))
                                    (list agent-workflow-directory agent-workflow-local-directory))))
               ;; Its findings too: one kept from before it had them has none.
               (same (and (nthcdr 3 cached) (eq (caar cached) roles) (equal (cdar cached) stamp)))
               (read (if same
                         (nth 1 cached)
                       (pcase-let* ((`(,flows . ,problems)
                                     (agent-workflow-flows directory :roles (mapcar #'car roles) :project project))
                                    (whole (not (assq 'error problems))))
                         (cons flows (append problems (agent-workspace--flows-unlabelled flows roles)
                                             (agent-workspace--flows-graph-problems flows whole))))))
               (findings (if same
                             (nth 3 cached)
                           (agent-workspace--flow-findings-of
                            (append (cdr read)
                                    (and (not (assq 'error (cdr read)))
                                         (agent-workspace--flows-unconnected (car read))))))))
          (unless agent-workspace--roles-quiet
            (dolist (problem (cdr read))
              (unless (member problem (cdr (nth 1 cached)))
                (display-warning 'agent-workspace (cadr problem) (car problem)))))
          (puthash project (list (cons roles stamp) read (float-time) findings) agent-workspace--flows-cache)
          read)))))

(defun agent-workspace-flows (&optional project)
  "PROJECT's flows (default: the current project's).
An alist of a name and its flow, a plist as Agent workflow's
`agent-workflow-flows' gives it (:description, :jobs...), those with errors
left out.  nil if it has none, or without Agent workflow."
  (car (agent-workspace--flows-read (or project (agent-workspace-project)))))

(defun agent-workspace-flow-problems (&optional project)
  "What's wrong with PROJECT's flow files: (error|warning MESSAGE) each."
  (cdr (agent-workspace--flows-read (or project (agent-workspace-project)))))

(defun agent-workspace-flow-findings (&optional project)
  "All that's found of PROJECT's flows, a plist each, the worst first.
Its problems (`agent-workspace-flow-problems'), then what's information
alone.  :level (error, warning or info), :flow, its file's name, :step, the
one it's about, or nil, :what, in words, :file and :line:
\(:level warning :flow \"change\" :step \"audit\" :what \"no other step's
outcome leads to it...\" :file \"/p/.agent-workspace/flows/change.yml\"
:line 12)."
  (let ((project (or project (agent-workspace-project))))
    (when (agent-workspace--flows-read project)
      (nth 3 (gethash project agent-workspace--flows-cache)))))

(defun agent-workspace-flows-why-none (&optional project)
  "Why PROJECT (default: the current project) has no flows, in words.
\"no flow files in .agent-workspace/flows/\", say; nil if it has some."
  (let ((project (or project (agent-workspace-project))))
    (unless (agent-workspace-flows project)
      (cond
       ((not (agent-workspace--flow-files (expand-file-name agent-workspace-flows-directory project)))
        (format "no flow files in %s" agent-workspace-flows-directory))
       ((not (require 'agent-workflow nil t))
        "Agent workflow, which reads the flow files, isn't installed")
       ((not (fboundp 'agent-workflow-flows))
        "the Agent workflow installed is too old to read flow files")
       ((agent-workspace-flow-problems project)
        "its flow files have errors: M-x agent-workspace-check-roles lists them")
       (t (format "no flow in the files of %s" agent-workspace-flows-directory))))))

;; ====== A FLOW'S WAYS ======

(defun agent-workspace--flow-job (flow job)
  "FLOW's job named JOB, a plist, or nil."
  (cdr (assoc job (plist-get flow :jobs))))

(defun agent-workspace--flow-ways (flow job)
  "Where each outcome of FLOW's JOB leads: ((OUTCOME DOES TARGET...)...).
DOES: on, to a later job, back, to an earlier one (TARGETs the jobs'
names), flow, the issue closed for others (TARGETs a (FLOW JOB) each), or
end, closed.  Of the ticket flow's approve, approved: continue and changes:
rerun build: ((\"approved\" on \"publish\") (\"changes\" back \"build\"))."
  (mapcar (pcase-lambda (`(,outcome . ,then))
            (cons outcome
                  (pcase then
                    ('continue
                     (if-let* ((next (cl-loop for (other . spec) in (plist-get flow :jobs)
                                              when (member job (plist-get spec :needs)) collect other)))
                         (cons 'on next)
                       (list 'end)))
                    (`(goto ,to) (list 'on to))
                    (`(rerun ,to) (list 'back to))
                    (`(flow . ,targets) (cons 'flow targets))
                    (_ (list 'end)))))
          (plist-get (agent-workspace--flow-job flow job) :outcomes)))

(defun agent-workspace--flow-reached (flow job does)
  "The jobs of FLOW reached from JOB by ways that do one of DOES.
Those a step away first, then those two away...: from the ticket flow's
build, by (on), review, approve, publish.  JOB itself only if a way leads
back to it."
  (let ((queue (list job))
        (reached nil))
    (while queue
      (let ((ways (agent-workspace--flow-ways flow (pop queue))))
        (dolist (do does)
          (pcase-dolist (`(,_ ,way . ,targets) ways)
            (when (eq way do)
              (dolist (target targets)
                (unless (member target reached)
                  (push target reached)
                  (setq queue (append queue (list target))))))))))
    (nreverse reached)))

(defun agent-workspace--flow-before-p (flow job other)
  "Non-nil if FLOW's JOB comes before OTHER, by what they need."
  (let ((queue (copy-sequence (plist-get (agent-workspace--flow-job flow other) :needs)))
        (seen nil))
    (while (and queue (not (member job seen)))
      (let ((need (pop queue)))
        (unless (member need seen)
          (push need seen)
          (setq queue (append queue (plist-get (agent-workspace--flow-job flow need) :needs))))))
    (and (member job seen) t)))

(defun agent-workspace--flow-starts (flow flows)
  "The jobs of FLOW an issue may start at, in its order.
Those that need no other, those after a first step of the user's, and
those an outcome of FLOWS (the project's) leads to."
  (let* ((jobs (plist-get flow :jobs))
         (first (cl-loop for (job . spec) in jobs unless (plist-get spec :needs) collect job))
         (after (seq-mapcat (lambda (job)
                              (when (equal (plist-get (agent-workspace--flow-job flow job) :role) "user")
                                (seq-mapcat (pcase-lambda (`(,_ ,does . ,targets)) (and (eq does 'on) targets))
                                            (agent-workspace--flow-ways flow job))))
                            first))
         (named (cl-loop for (_ . other) in flows
                         append (cl-loop for (job . _) in (plist-get other :jobs)
                                         append (cl-loop for (_ does . targets) in (agent-workspace--flow-ways other job)
                                                         when (eq does 'flow)
                                                         append (cl-loop for (name to) in targets
                                                                         when (equal name (plist-get flow :name))
                                                                         collect to))))))
    (seq-filter (lambda (job) (member job (append first after named))) (mapcar #'car jobs))))

(defun agent-workspace-flow-starts (project name)
  "How a new issue of PROJECT is filed in its flow NAME, by step.
\((JOB :labels LABELS :role-labels LABELS :status STATUS)...), for each
step an issue may start at (`agent-workspace--flow-starts').  :labels, what
it gets: its role's label, flow:NAME, and step:JOB when the two don't say
the step.  :role-labels, all of its role's: one of them may take the place
of the first, which :labels has.  :status, open, or blocked at a step of
the user's.  Of the ticket flow, for its build:
\(\"build\" :labels (\"build\" \"flow:ticket\") :role-labels (\"build\")
:status \"open\")."
  (let* ((flows (agent-workspace-flows project))
         (flow (cdr (assoc name flows))))
    (mapcar (lambda (job)
              (pcase-let ((`(,label . ,step) (agent-workspace--flow-step-labels project flow job)))
                (list job
                      :labels (delq nil (list label (concat "flow:" name) step))
                      :role-labels (and label (agent-workspace--role-labels
                                               project (plist-get (agent-workspace--flow-job flow job) :role)))
                      :status (agent-workspace--flow-step-status flow job))))
            (agent-workspace--flow-starts flow flows))))

;; ====== THE FLOWS AS ONE GRAPH ======

(defun agent-workspace--flows-arrows (flows)
  "Where each step of FLOWS leads: (((FLOW . JOB) TO...)...).
TO, one for each way of its outcomes: the (FLOW . JOB) it leads to, in its
flow or another, or nil, the work ending there.  nil too when it leads to
a flow that isn't among FLOWS, its file with errors: where that one leads
isn't known."
  (cl-loop for (name . flow) in flows
           append (cl-loop for (job . _) in (plist-get flow :jobs)
                           collect (cons (cons name job)
                                         (seq-mapcat
                                          (pcase-lambda (`(,_ ,does . ,targets))
                                            (pcase does
                                              ('end (list nil))
                                              ('flow (mapcar (pcase-lambda (`(,other ,at))
                                                               (and (agent-workspace--flow-job (cdr (assoc other flows)) at)
                                                                    (cons other at)))
                                                             targets))
                                              (_ (mapcar (lambda (to) (cons name to)) targets))))
                                          (agent-workspace--flow-ways flow job))))))

(defun agent-workspace--flows-endless (arrows)
  "The steps of ARROWS (`agent-workspace--flows-arrows') no path ends from.
Every way from them leads round a loop, or into one."
  (let ((left arrows)
        (ending (list nil))
        (more t))
    ;; Back from the ends: a step one of whose ways leads to an ending one.
    (while more
      (setq more (seq-filter (lambda (arrow) (seq-some (lambda (to) (member to ending)) (cdr arrow))) left)
            ending (append (mapcar #'car more) ending)
            left (seq-difference left more #'eq)))
    (mapcar #'car left)))

(defun agent-workspace--flows-graph-problems (flows whole)
  "What's wrong with where the steps of FLOWS lead, all together: warnings.
As `agent-workflow-flows' gives its problems: a step that needs another
but that no other's outcome leads to, and one from which no path ends.  A
loop with a way out is none.  WHOLE: no flow was left out for its errors;
else a step may be led to by one that was, so none is said not to be."
  (let* ((arrows (agent-workspace--flows-arrows flows))
         (endless (agent-workspace--flows-endless arrows)))
    (cl-loop for (name . flow) in flows
             for file = (plist-get flow :file)
             append (cl-loop for (job . spec) in (plist-get flow :jobs)
                             for step = (cons name job)
                             for wrong = (delq nil
                                               (list (and whole (plist-get spec :needs)
                                                          (not (seq-some (pcase-lambda (`(,from . ,to))
                                                                           (and (not (equal from step)) (member step to)))
                                                                         arrows))
                                                          "no other step's outcome leads to it, so no issue gets there")
                                                     (and (member step endless)
                                                          "every way from it leads round a loop, so its work never ends")))
                             append (mapcar (lambda (what)
                                              (agent-workspace--flow-problem
                                               'warning file (agent-workspace--flow-job-line file job)
                                               (format "step %s: %s" job what)))
                                            wrong)))))

(defun agent-workspace--flows-unconnected (flows)
  "Those of FLOWS connected to no other, if there are several.
Information each, as a problem is given: work may well stay in one flow."
  (when (cdr flows)
    (let ((across (cl-loop for ((name . _) . to) in (agent-workspace--flows-arrows flows)
                           append (cl-loop for (other . _) in to
                                           when (and other (not (equal other name))) append (list name other)))))
      (cl-loop for (name . flow) in flows
               unless (member name across)
               collect (agent-workspace--flow-problem
                        'info (plist-get flow :file) 1
                        "not connected to another flow: no outcome leads from it to one, or from one to it")))))

(defun agent-workspace--flow-findings-of (problems)
  "PROBLEMS, information among them, as `agent-workspace-flow-findings' has them."
  (let ((levels '(error warning info)))
    (seq-sort-by (lambda (finding) (seq-position levels (plist-get finding :level))) #'<
                 (mapcar (pcase-lambda (`(,level ,_ ,file ,line ,what))
                           (let ((step (agent-workspace--flow-line-job file line)))
                             (list :level level :flow (file-name-base file) :step step
                                   ;; Its step is said beside it.
                                   :what (if step
                                             (string-remove-prefix (format "job %s: " step)
                                                                   (string-remove-prefix (format "step %s: " step) what))
                                           what)
                                   :file file :line line)))
                         problems))))

;; ====== WHERE ITS LABELS SAY AN ISSUE IS ======

(defun agent-workspace--flow-labelled (labels kind)
  "What LABELS say of KIND: (\"ticket\") for flow of (\"build\" \"flow:ticket\")."
  (let ((prefix (concat kind ":")))
    (seq-keep (lambda (label) (and (string-prefix-p prefix label) (substring label (length prefix)))) labels)))

(defun agent-workspace--flow-broken (project labels)
  "Why a flow LABELS name can't be followed in PROJECT, its file with errors.
With the first one: \"flow:ticket: its file has errors
\(.agent-workspace/flows/ticket.yml:7: role bulder: no such role)\".  nil if
none they name has any, and without Agent workflow."
  (when-let* ((names (agent-workspace--flow-labelled labels "flow"))
              (problems (agent-workspace-flow-problems project)))
    (seq-some (lambda (name)
                (pcase (seq-find (pcase-lambda (`(,level ,_ ,file . ,_))
                                   (and (eq level 'error) (equal (file-name-base file) name)))
                                 problems)
                  (`(,_ ,_ ,file ,line ,what)
                   (format "flow:%s: its file has errors (%s%s:%d: %s)" name agent-workspace-flows-directory
                           (file-name-nondirectory file) line what))))
              names)))

(defun agent-workspace--flow-of (project labels)
  "The flow LABELS put an issue of PROJECT in: (FLOW . PROBLEM).
FLOW nil in none; PROBLEM why, in words, if LABELS name one all the same: a
flow or a step there isn't, several, or one whose file has errors, the
project's only one too.  In a project without flow files, none."
  (when-let* ((names (agent-workspace--flow-labelled labels "flow"))
              (known (list (agent-workspace-flows project) (agent-workspace--flow-broken project labels)))
              ;; Its files all with errors: it has flows all the same.
              ((or (car known) (agent-workspace-flow-problems project))))
    (pcase-let* ((`(,flows ,broken) known)
                 (flow (cdr (assoc (car names) flows)))
                 (steps (agent-workspace--flow-labelled labels "step"))
                 (problem (cond (broken)
                                ((cdr names) (format "several flows: %s" (string-join names ", ")))
                                ((not flow) (format "flow:%s: no such flow (%s)" (car names)
                                                    (if flows (string-join (mapcar #'car flows) ", ") "none without errors")))
                                ((cdr steps) (format "several steps: %s" (string-join steps ", ")))
                                ((and steps (not (agent-workspace--flow-job flow (car steps))))
                                 (format "step:%s: no such step in %s (%s)" (car steps) (car names)
                                         (string-join (mapcar #'car (plist-get flow :jobs)) ", "))))))
      (cons (unless problem flow) problem))))

(defun agent-workspace--flow-missing (project issue)
  "Why ISSUE (a plist) of PROJECT, which has flows, is in none, in words.
Its labels name one there isn't, or one whose file has errors
\(`agent-workspace--flow-of's problem), or it's an open issue for a role, not
an epic, with no flow: label.  nil if it's in one, if none is missed, and
in a project without flows."
  (let ((labels (plist-get issue :labels)))
    (if (agent-workspace--flow-labelled labels "flow")
        (cdr (agent-workspace--flow-of project labels))
      (and labels
           (not (eq (plist-get issue :status) 'closed))
           (not (equal (plist-get issue :type) "epic"))
           (agent-workspace-flows project)
           (agent-workspace--issue-role project labels)
           "no flow: label"))))

(defun agent-workspace--flow-place (project flow labels &optional last)
  "Where LABELS say an issue of PROJECT is in FLOW: (:job JOB :role ROLE).
Its role alone, no :job, when FLOW is nil or has no step of that role; nil
when they don't say, or don't put it in FLOW.  :guess, non-nil when its role
has several steps there and no step: label says which: the first that
follows from LAST, the job it was at before (LAST itself if it's one of
them)."
  (let ((role (agent-workspace--issue-role project labels))
        (step (car (agent-workspace--flow-labelled labels "step")))
        (name (car (agent-workspace--flow-labelled labels "flow"))))
    (cond
     ((null flow) (and role (list :role role)))
     ;; Before it was put in this flow, it was in another, or in none.
     ((not (equal name (plist-get flow :name))) nil)
     (step (when-let* ((job (agent-workspace--flow-job flow step)))
             (list :job step :role (plist-get job :role))))
     (role
      (let ((jobs (cl-loop for (job . spec) in (plist-get flow :jobs)
                           when (equal (plist-get spec :role) role) collect job)))
        (append (list :job (if (and (cdr jobs) last)
                               (or (car (member last jobs))
                                   (seq-find (lambda (job) (member job jobs))
                                             (agent-workspace--flow-reached flow last '(on back)))
                                   (car jobs))
                             (car jobs))
                      :role role)
                (and (cdr jobs) (list :guess t))))))))

;; ====== ITS HISTORY ======

(defun agent-workspace--flow-again-words (job)
  "The words a note starts with when JOB is done again: \"Again at review\".
A step that reruns itself moves no label: its new round is told from any
other note by them (`agent-workspace--flow-again')."
  (concat "Again at " job))

(defun agent-workspace--flow-again (event)
  "The step EVENT (bd history's) says is done again: (JOB WHY), or nil.
By the note it adds: \"Again at review: The tests changed.\" is
\(\"review\" \"The tests changed.\"), WHY nil without any."
  (when-let* ((value (alist-get 'new_value event))
              ;; Its notes whole, each time: read only when they may say it.
              ((string-search (agent-workspace--flow-again-words "") value))
              (added (agent-workspace--flow-note-added event))
              ((stringp added))
              ((string-match (concat "\\`" (agent-workspace--flow-again-words "\\([^ \t\n:]+\\)\\(?:[:\n]\\|\\'\\)"))
                             added)))
    (let ((job (match-string 1 added))
          (why (string-trim (substring added (match-end 0)))))
      (list job (unless (string-empty-p why) why)))))

(defun agent-workspace--flow-event (event)
  "EVENT (bd history's) as a change: a plist, or nil if it moves nothing.
:time, :actor, :kind (change, claimed, closed or reopened; created, filed),
:added and :removed (labels), what it sets of :status and :assignee
\(\"\" for nobody), and :again, the step it says is done again
\(`agent-workspace--flow-again')."
  (when-let* ((time (agent-workspace--reader-time (alist-get 'created_at event))))
    (let* ((type (alist-get 'event_type event))
           (comment (or (alist-get 'comment event) ""))
           (value (or (alist-get 'new_value event) ""))
           (again (agent-workspace--flow-again event))
           (change (append (list :time time :actor (alist-get 'actor event)
                                 :kind (if (member type '("created" "claimed" "closed" "reopened")) (intern type) 'change))
                           (and again (list :again again)))))
      (cond
       ((string-match "\\`\\(Added\\|Removed\\) label: \\(.+\\)\\'" comment)
        (append change (list (if (equal (match-string 1 comment) "Added") :added :removed)
                             (list (match-string 2 comment)))))
       ((member type '("closed" "reopened" "created"))
        change)
       ((string-prefix-p "{" value)
        (when-let* ((new (condition-case nil
                             (json-parse-string value :object-type 'alist :null-object nil :false-object nil)
                           (json-error nil)))
                    ((or again (assq 'status new) (assq 'assignee new))))
          (append change
                  (and (assq 'status new) (list :status (alist-get 'status new)))
                  (and (assq 'assignee new) (list :assignee (or (alist-get 'assignee new) ""))))))))))

(defun agent-workspace--flow-changes (events)
  "EVENTS (bd history's, an issue's) as the changes they made, oldest first.
What one actor did at once is one change: bd writes a hand-over (its
labels, its status, its assignee) as an event each, in any order.  Of one
second, a claim comes last: it takes what was just handed on."
  (let ((changes nil))
    (dolist (event (seq-sort-by (lambda (change)
                                  (+ (plist-get change :time)
                                     (pcase (plist-get change :kind) ('created 0) ('claimed 0.2) (_ 0.1))))
                                #'<
                                (delq nil (mapcar #'agent-workspace--flow-event
                                                  (agent-workspace--reader-by-time events)))))
      (let ((last (car changes)))
        (if (and last
                 (eq (plist-get event :kind) 'change)
                 (memq (plist-get last :kind) '(change created))
                 (equal (plist-get event :actor) (plist-get last :actor))
                 (<= (- (plist-get event :time) (plist-get last :time)) agent-workspace--flow-at-once))
            (progn
              (pcase-dolist (`(,key ,other) '((:added :removed) (:removed :added)))
                (dolist (label (plist-get event key))
                  (setq last (plist-put last other (remove label (plist-get last other)))
                        last (plist-put last key (cons label (remove label (plist-get last key)))))))
              (dolist (key '(:status :assignee :again))
                (when (plist-member event key)
                  (setq last (plist-put last key (plist-get event key)))))
              (setcar changes last))
          (push event changes))))
    (nreverse changes)))

(defun agent-workspace--flow-note-added (event)
  "What EVENT (bd history's) added to its issue's notes, or nil.
`rewritten' if it wrote them anew.  bd's event has the issue before it, its
notes with it."
  (cl-flet ((notes (key)
              (let ((value (alist-get key event)))
                (and (stringp value) (string-prefix-p "{" value)
                     (condition-case nil
                         (alist-get 'notes (json-parse-string value :object-type 'alist
                                                              :null-object nil :false-object nil))
                       (json-error nil))))))
    (agent-workspace--reader-notes-diff (notes 'old_value) (notes 'new_value))))

(defun agent-workspace--flow-note (events time actor)
  "What ACTOR added to an issue's notes at TIME, by EVENTS, or nil.
In the change made then: \"Misses the escapes.\", the --append-notes of the
command that sent it back."
  (cl-loop for event in events
           for at = (agent-workspace--reader-time (alist-get 'created_at event))
           for added = (and at (equal (alist-get 'actor event) actor)
                            (<= (abs (- at time)) agent-workspace--flow-at-once)
                            (agent-workspace--flow-note-added event))
           when (stringp added) return added))

(defun agent-workspace--flow-labels-before (labels changes)
  "The labels an issue had before CHANGES, LABELS those it has after them."
  (dolist (change (reverse changes) labels)
    (setq labels (seq-union (seq-difference labels (plist-get change :added)) (plist-get change :removed)))))

(defun agent-workspace--flow-move (flow from to)
  "What FLOW says of an issue moved from its job FROM to its job TO.
\(OUTCOMES BACK OFF): the names of FROM's outcomes that lead there; non-nil
BACK if it was sent back; OFF, why it's off FLOW's path, or nil."
  (let ((ways (seq-filter (pcase-lambda (`(,_ ,does . ,targets)) (and (memq does '(on back)) (member to targets)))
                          (agent-workspace--flow-ways flow from))))
    (if ways
        (list (mapcar #'car ways) (and (seq-every-p (lambda (way) (eq (nth 1 way) 'back)) ways) t) nil)
      (list nil (agent-workspace--flow-before-p flow to from) (format "%s doesn't lead to %s" from to)))))

(defun agent-workspace--flow-reruns-itself-p (flow job)
  "Non-nil if an outcome of FLOW's JOB is to do JOB again."
  (seq-some (pcase-lambda (`(,_ ,does . ,targets)) (and (eq does 'back) (member job targets)))
            (agent-workspace--flow-ways flow job)))

(defun agent-workspace--flow-closing (flow job)
  "What FLOW says of an issue closed at its JOB: (OUTCOMES OFF).
The names of JOB's outcomes that close it; why it's off FLOW's path, if
none does."
  (let ((ways (agent-workspace--flow-ways flow job)))
    (if-let* ((closing (seq-filter (lambda (way) (memq (nth 1 way) '(flow end))) ways)))
        (list (mapcar #'car closing) nil)
      (list nil (format "closed at %s, which leads to %s" job
                        (string-join (seq-uniq (seq-mapcat #'cddr ways)) ", "))))))

(defun agent-workspace--flow-led-p (flow before job)
  "Non-nil if an issue put in FLOW at JOB came there as FLOW says.
BEFORE: its steps from before (`agent-workspace--flow-before'): the last
one leads to JOB, or is JOB, and on its path."
  (when-let* ((last (car (last before)))
              (from (plist-get last :job)))
    (if (equal from job)
        (not (plist-get last :off))
      (not (nth 2 (agent-workspace--flow-move flow from job))))))

(defun agent-workspace--flow-arrival (project flow place steps time &optional before)
  "The step begun by an issue of PROJECT coming to PLACE at TIME, and STEPS.
STEPS, those before, the newest first; returned with the new one before
them, the one it leaves ended.  FLOW: its flow, or nil.  BEFORE: its steps
from before it was put in FLOW (`agent-workspace--flow-before')."
  (let* ((job (plist-get place :job))
         (key (if flow :job :role))
         (name (plist-get place key))
         (last (car steps))
         (again (plist-get last :closed))
         (from (plist-get last :job))
         (step (append (list :job job :role (plist-get place :role)) (and flow job (agent-workspace--flow-workflow flow job))
                       (list :round (1+ (seq-count (lambda (step) (and name (equal (plist-get step key) name))) steps))
                             :since time)
                       (and (plist-get place :guess) (list :guess t))))
         (outcomes nil) (back nil) (off nil))
    (cond
     ;; Opened again: where it goes then is nobody's outcome.
     (again)
     ((and flow (not job))
      (setq off (format "%s has no step of the %ss" (plist-get flow :name) (plist-get place :role))))
     ((and flow last from)
      (pcase-setq `(,outcomes ,back ,off) (agent-workspace--flow-move flow from job)))
     ((and flow (not last))
      (let ((starts (agent-workspace--flow-starts flow (agent-workspace-flows project))))
        (unless (or (member job starts) (agent-workspace--flow-led-p flow before job))
          (setq off (format "it started at %s: %s starts at %s" job (plist-get flow :name) (string-join starts ", "))))))
     ;; By its roles alone: to one that had it before the one it leaves.
     ((and last (not flow))
      (let ((order (seq-uniq (mapcar (lambda (step) (plist-get step :role)) (reverse steps)))))
        (setq back (member (plist-get last :role) (cdr (member name order)))))))
    (when back (setq step (plist-put step :returned t)))
    (when off (setq step (plist-put step :off off)))
    (cons step
          (if (or (null last) again)
              steps
            (cons (append (list :state (if back 'back 'done) :until time :outcomes outcomes) last)
                  (cdr steps))))))

(defun agent-workspace--flow-workflow (flow job)
  "(:workflow NAME) if FLOW's JOB is a workflow, else nil."
  (when-let* ((workflow (plist-get (agent-workspace--flow-job flow job) :workflow)))
    (list :workflow workflow)))

(defun agent-workspace--flow-before (project issue flow events)
  "The steps of FLOW that ISSUE of PROJECT did before it was put in FLOW.
By EVENTS, oldest first, as if it had been in FLOW: who did them, and with
which labels, for the work sent back to one.  None if it was filed in FLOW,
and without FLOW.  The last may be the one it was put in FLOW at."
  (when-let* ((flow)
              (label (concat "flow:" (plist-get flow :name)))
              (changes (agent-workspace--flow-changes events))
              ((not (member label (agent-workspace--flow-labels-before (plist-get issue :labels) changes))))
              (put (seq-find (lambda (change) (member label (plist-get change :added))) changes))
              ((not (eq (plist-get put :kind) 'created))))
    (seq-filter (lambda (step) (< (or (plist-get step :since) 0) (plist-get put :time)))
                (agent-workspace--flow-steps project issue flow events nil t))))

(defun agent-workspace--flow-steps (project issue flow events &optional before unlabelled)
  "The steps ISSUE of PROJECT went through in FLOW, by EVENTS, oldest first.
A plist each, as `agent-workspace-issue-flow' describes them, the last the
one it's at.  They begin as it gets FLOW's label; BEFORE, those from before
it (`agent-workspace--flow-before').  UNLABELLED non-nil: in FLOW while it
had no flow: label too.  FLOW nil: by its roles.  EVENTS nil (not read):
only where its labels say it is."
  (let* ((changes (agent-workspace--flow-changes events))
         (labels (agent-workspace--flow-labels-before (plist-get issue :labels) changes))
         (status "open") (assignee nil) (steps nil))
    (cl-labels
        ((put (key value) (setcar steps (plist-put (car steps) key value)))
         ;; Its labels, as they're followed.
         (followed ()
           (if (and unlabelled (not (agent-workspace--flow-labelled labels "flow")))
               (cons (concat "flow:" (plist-get flow :name)) labels)
             labels))
         (away () (and flow (not (member (concat "flow:" (plist-get flow :name)) (followed)))))
         (held () (and assignee (not (string-empty-p assignee)) assignee))
         ;; Who has the step it's at, and since when they're on it.
         (take (time)
           (when (and steps (not (plist-get (car steps) :closed)) (not (away)))
             (when (held) (put :agent (held)))
             (when (and (equal status "in_progress") (not (plist-get (car steps) :started)))
               (put :started time))))
         ;; Its role's labels there, the last it had: a hand-over takes them.
         (label ()
           (when-let* ((steps)
                       ((not (plist-get (car steps) :closed)))
                       ((not (away)))
                       (its (seq-intersection (agent-workspace--role-labels project (plist-get (car steps) :role))
                                              labels)))
             (put :labels its)))
         (arrive (time)
           (when-let* ((place (agent-workspace--flow-place project flow (followed) (plist-get (car steps) :job)))
                       ((or (null steps)
                            (plist-get (car steps) :closed)
                            (not (equal (list (plist-get place :job) (plist-get place :role))
                                        (list (plist-get (car steps) :job) (plist-get (car steps) :role)))))))
             (setq steps (agent-workspace--flow-arrival project flow place steps time before))))
         ;; Its step done again: AGAIN, a note's (JOB WHY), in a flow that
         ;; says it may be; else a note as any other.
         (redo (again time)
           (when-let* ((job (car again))
                       ((equal job (plist-get (car steps) :job)))
                       ((not (plist-get (car steps) :closed)))
                       ((agent-workspace--flow-reruns-itself-p flow job)))
             (setq steps (agent-workspace--flow-arrival
                          project flow (list :job job :role (plist-get (car steps) :role)
                                             :guess (plist-get (car steps) :guess))
                          steps time))
             (when (cadr again)
               (setcar (cdr steps) (plist-put (cadr steps) :reason (cadr again)))))))
      ;; Its labels from before its first event (none, when bd has them all).
      (arrive (and changes (agent-workspace--reader-time (plist-get issue :created))))
      (label)
      (dolist (change changes)
        (let ((time (plist-get change :time)))
          (redo (plist-get change :again) time)
          (setq labels (seq-union (seq-difference labels (plist-get change :removed)) (plist-get change :added)))
          (when (plist-member change :status) (setq status (plist-get change :status)))
          (when (plist-member change :assignee) (setq assignee (plist-get change :assignee)))
          (pcase (plist-get change :kind)
            ('closed
             (setq status "closed")
             (when (and steps (not (plist-get (car steps) :closed)))
               (pcase-let ((`(,outcomes ,off) (and (plist-get (car steps) :job)
                                                   (agent-workspace--flow-closing flow (plist-get (car steps) :job)))))
                 (unless (or (plist-get (car steps) :agent) (equal (plist-get (car steps) :role) "user"))
                   (put :agent (plist-get change :actor)))
                 (put :state 'done) (put :until time) (put :closed t) (put :outcomes outcomes)
                 (when off (put :off off)))))
            ('reopened (setq status "open") (arrive time))
            (_
             (let ((before (car steps)))
               (unless (equal status "closed") (arrive time))
               ;; Moved on by one who never claimed it: they did it.
               (when-let* (((cdr steps))
                           ((not (eq before (car steps))))
                           (left (cadr steps))
                           ((not (or (plist-get left :agent) (equal (plist-get left :role) "user")))))
                 (setcar (cdr steps) (plist-put left :agent (plist-get change :actor))))
               ;; Sent back: why, the note written with it.
               (when-let* (((not (eq before (car steps))))
                           ((eq (plist-get (cadr steps) :state) 'back))
                           (reason (agent-workspace--flow-note events time (plist-get change :actor))))
                 (setcar (cdr steps) (plist-put (cadr steps) :reason reason))))
             (take time))))
        (label)))
    (nreverse steps)))

;; ====== WHAT ITS STEPS COST ======

(defun agent-workspace--flow-costs (id steps entries)
  "STEPS (issue ID's, oldest first) with what each cost, by ENTRIES.
ENTRIES, the crew's log's (`agent-workspace-log-entries', the newest
first): :tokens, :cost and :currency put on each step whose usage they
have; not on one begun before the oldest of them, its usage maybe dropped."
  (let* ((names (agent-workspace--log-names (reverse entries)))
         (now-named (lambda (name) (and name (gethash name names name))))
         (oldest (plist-get (car (last entries)) :time))
         (spent (mapcar (lambda (_) (list 0 0 nil)) steps)))
    (dolist (entry entries)
      (when-let* (((eq (plist-get entry :kind) 'usage))
                  ((equal (plist-get entry :issue) id))
                  (time (plist-get entry :time))
                  (agent (funcall now-named (plist-get entry :agent)))
                  ;; Its agent's last step by then; none of its: the one the
                  ;; issue was at.
                  (begun (cl-loop for step in steps for i from 0
                                  when (and (plist-get step :since) (<= (plist-get step :since) time))
                                  collect (cons i step)))
                  (at (car (or (seq-find (pcase-lambda (`(,_ . ,step))
                                           (equal (funcall now-named (plist-get step :agent)) agent))
                                         (reverse begun))
                               (car (last begun)))))
                  (sum (nth at spent)))
        (cl-incf (nth 0 sum) (or (plist-get entry :tokens) 0))
        (cl-incf (nth 1 sum) (or (plist-get entry :cost) 0))
        ;; The newest first: its last currency.
        (unless (nth 2 sum) (setf (nth 2 sum) (plist-get entry :currency)))))
    (cl-loop for step in steps
             for (tokens cost currency) in spent
             for from = (or (plist-get step :started) (plist-get step :since))
             collect (if (and oldest from (>= from oldest) (or (> tokens 0) (> cost 0)))
                         (append step (list :tokens tokens :cost cost :currency (or currency "USD")))
                       step))))

;; ====== THE ISSUES ITS OUTCOMES LED TO ======

(defun agent-workspace--flow-leads (flows flow jobs name job)
  "The ways out of JOBS of FLOW to the flow NAME, at JOB: ((OUTCOME FROM)...).
JOB, the one another issue is at there (nil: not known): the one the way
leads to, or one after it.  Not known, only out of FLOW, whose own issues
would all fit.  FLOWS: the project's."
  (cl-loop for from in jobs
           append (cl-loop for (outcome does . targets) in (agent-workspace--flow-ways flow from)
                           when (and (eq does 'flow)
                                     (cl-loop for (to at) in targets
                                              thereis (and (equal to name)
                                                           (if job
                                                               (or (equal job at)
                                                                   (agent-workspace--flow-before-p
                                                                    (cdr (assoc name flows)) at job))
                                                             (not (equal name (plist-get flow :name)))))))
                           collect (list outcome from))))

(defun agent-workspace--flow-links (project flow steps linked)
  "The issues of LINKED that FLOW's outcomes tie to an issue of PROJECT.
STEPS, that issue's; LINKED, the issues it's linked to in bd (issue
plists).  (LEADS-TO COMES-FROM), as `agent-workspace-issue-flow' describes
them."
  (let* ((flows (agent-workspace-flows project))
         (jobs (seq-uniq (delq nil (mapcar (lambda (step) (plist-get step :job)) steps))))
         (leads nil) (comes nil))
    (dolist (other linked)
      (when-let* ((its (car (agent-workspace--flow-of project (plist-get other :labels)))))
        (let* ((place (agent-workspace--flow-place project its (plist-get other :labels)))
               (job (and (not (plist-get place :guess)) (plist-get place :job)))
               (name (plist-get its :name))
               (entry (lambda (way)
                        (list :id (plist-get other :id) :title (plist-get other :title)
                              :status (plist-get other :status) :flow name :job job
                              :outcome (nth 0 way) :from (nth 1 way)))))
          (if-let* ((ways (agent-workspace--flow-leads flows flow jobs name job)))
              (push (funcall entry (car ways)) leads)
            (when-let* ((job)
                        (ways (cl-loop for mine in jobs
                                       append (agent-workspace--flow-leads flows its (list job) (plist-get flow :name) mine))))
              (push (funcall entry (car ways)) comes))))))
    (list (nreverse leads) (nreverse comes))))

;; ====== AN ISSUE IN ITS FLOW ======

(cl-defun agent-workspace-issue-flow (project issue &key events linked log runs)
  "Where ISSUE of PROJECT is in its flow, how it came there, what's next.

ISSUE: an issue plist (:id, :status, :assignee, :labels, :created), as
`agent-workspace-issues-fetched-functions' gives them.  EVENTS: its
history, bd's JSON (bd history ID --events); without it, only where it is
now.  LINKED: the issues it's linked to, issue plists.  LOG: its crew's
log's entries (`agent-workspace-log-entries'), for what its steps cost.
RUNS: what its crew's commands were of its steps' parts
\(`agent-workspace-flow-part-runs').

A plist:
:flow, its flow's name; nil in none: its steps are its roles' then;
:problem, why not, in words, if its labels name one all the same;
:job, the step it's at, and :role, its role (\"user\": yours); :guess,
non-nil if only its role says which step, and it has several there;
:state, waiting, working, user (waiting for you), returned (sent back, not
taken again yet) or closed; :returned, non-nil if it was sent back to this
step, taken again or not; :round, how many times it came to it;
:off, why it's off its flow's path, in words, or nil;
:steps, those it went through, oldest first, the one it's at last;
:to-come, those that may follow, in its flow's order, each (:job :role
:round), :workflow too if it's one; in no flow, the role it goes to next;
:ways, where its step's outcomes lead (`agent-workspace--flow-ways');
:leads-to and :comes-from, the issues its flow's outcomes led to, and the
one that led to it: (:id :title :status :flow :job :outcome :from), FROM
the step whose OUTCOME it was;
:before, put in its flow after it was filed: the steps it did before that,
of those its flow has, none of them in :steps.

A step: :job, :role, :workflow, :round, :guess, :returned and :off, as
above; :state, that of the issue, for the one it's at, else done, or back
if it sent the work back; :agent, who had it (of a step of the user's, the
agent that asked); :labels, those of its role the issue had there, the
last; :since, when the issue came to it, :started, when it was
taken, :until, when it was left (`float-time's); :outcomes, the names of
those that lead where it went; :reason, of one that sent the work back, the
note added to the issue as it did, if any; :tokens, :cost and :currency, if
LOG has them; :parts, if its flow lists some: those it went through, in the
order they ran, then those to come (`agent-workspace--flow-parts-put')."
  (pcase-let* ((`(,flow . ,problem) (agent-workspace--flow-of project (plist-get issue :labels)))
               (before (agent-workspace--flow-before project issue flow events))
               (steps (agent-workspace--flow-steps project issue flow events before))
               (steps (if log (agent-workspace--flow-costs (plist-get issue :id) steps log) steps))
               (closed (eq (plist-get issue :status) 'closed))
               (last (car (last steps)))
               ;; Its labels say no step now: it's at none, whatever it was at.
               (at (and last (or closed (agent-workspace--flow-place project flow (plist-get issue :labels)
                                                                     (plist-get last :job)))
                        last))
               (job (plist-get at :job))
               (state (cond (closed 'closed)
                            ((equal (plist-get at :role) "user") 'user)
                            ((eq (plist-get issue :status) 'in_progress) 'working)
                            ((plist-get at :returned) 'returned)
                            (t 'waiting)))
               (`(,leads ,comes) (and flow (agent-workspace--flow-links project flow steps linked)))
               (again (lambda (key name) (1+ (seq-count (lambda (step) (equal (plist-get step key) name)) steps)))))
    (when flow
      (setq steps (agent-workspace--flow-parts-put
                   flow steps (seq-filter (lambda (run) (equal (plist-get run :issue) (plist-get issue :id))) runs)
                   closed)
            last (car (last steps))))
    (when (and at (not closed))
      (setq steps (append (butlast steps) (list (append (list :state state) last)))))
    (list :flow (plist-get flow :name) :problem problem
          :job job :role (plist-get at :role) :guess (plist-get at :guess)
          :state state :returned (plist-get at :returned) :round (plist-get at :round)
          :off (cond (at (plist-get at :off))
                     (flow (format "no label says its step in %s" (plist-get flow :name))))
          :steps steps
          :to-come (cond
                    ((or closed (not at)) nil)
                    (job
                     (let ((reached (agent-workspace--flow-reached flow job '(on))))
                       (cl-loop for (name . spec) in (plist-get flow :jobs)
                                when (member name reached)
                                collect (append (list :job name :role (plist-get spec :role))
                                                (agent-workspace--flow-workflow flow name)
                                                (list :round (funcall again :job name))))))
                    ((not flow)
                     (when-let* ((next (car (agent-workspace-hands-to project (plist-get at :role)))))
                       (list (list :job nil :role next :round (funcall again :role next))))))
          :ways (and job (not closed) (agent-workspace--flow-ways flow job))
          :leads-to leads :comes-from comes
          :before (seq-filter (lambda (step) (plist-get step :job)) before))))

(defun agent-workspace--flow-done (at)
  "The steps the issue AT its step (`agent-workspace-issue-flow') did.
Oldest first, those from before it was put in its flow too: whose a step
was, for the work sent back to it."
  (append (plist-get at :before) (plist-get at :steps)))

(defun agent-workspace-issue-flow-read (project id callback)
  "Issue ID of PROJECT read from bd, in the background, and its crew's log.
CALLBACK called with where it is in its flow, how it came there and what's
next (`agent-workspace-issue-flow'), or with the symbol `error' if bd
failed.  Return bd's processes: deleted, CALLBACK gets `error'."
  (let ((answers nil)
        (left 3))
    (cl-labels
        ((got (key)
           (lambda (json)
             (setq answers (plist-put answers key json))
             (when (= (cl-decf left) 0) (done))))
         (done ()
           (cond
            ((or (memq 'error answers) (null (plist-get answers :issue))) (funcall callback 'error))
            ;; What it cost, once its log is all read.
            ((agent-workspace--log-reading-p project) (run-at-time 0.1 nil #'done))
            (t
             (let ((issue (car (plist-get answers :issue))))
               (funcall callback
                        (agent-workspace-issue-flow
                         project (agent-workspace--issue issue)
                         :events (plist-get answers :events)
                         :linked (mapcar #'agent-workspace--issue
                                         (seq-remove (lambda (other)
                                                       (equal (alist-get 'dependency_type other) "parent-child"))
                                                     (append (alist-get 'dependencies issue)
                                                             (plist-get answers :dependents))))
                         :log (agent-workspace-log-entries project)
                         :runs (agent-workspace-flow-part-runs project))))))))
      (list (agent-workspace--bd project (list "show" id "--json") (got :issue))
            (agent-workspace--bd project (list "history" id "--events" "--json") (got :events))
            (agent-workspace--bd project (list "dep" "list" id "--direction" "up" "--json") (got :dependents))))))

(provide 'agent-workspace-flows)

;;; agent-workspace-flows.el ends here
