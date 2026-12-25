;;; agent-workspace-flow-prompt.el --- An agent told where its issue goes next in its flow  -*- lexical-binding: t; -*-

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

;; What an issue's prompt says of its flow (flows.el): the step it's at,
;; that step's outcomes, and the bd command that follows each.
;;
;; Said with the issue, whoever gives it (you, a loop):
;; `agent-workspace--issue-prompt-to'.  A session started again (r, woken)
;; with the issue its agent holds gets no such message: it's told the same
;; as it starts (`agent-workspace--flow-context').  The steps after it
;; too, as long as the agent keeps the issue: a step of yours, which it asks
;; you about, holding the issue meanwhile, and one of its own role.  A
;; reviewer is told review, your approve and publish at once.
;;
;; A command moves the issue's labels: its role's, and step:, when the
;; role's label alone doesn't say which step; one it has all the same, filed
;; with it, goes too.  Handed to another role, it's open and nobody's; sent
;; back, it's the agent's that did that step, while the crew has it, with the
;; label it had there.  A role of several labels: all of them are told, to
;; pick from.  A step that reruns itself moves nothing: its agent keeps the
;; issue, and a note says it's done again, in words its history counts a round
;; by (`agent-workspace--flow-again-words').  An outcome that leads to another
;; flow gives the other issue's labels, links the two and closes this one.
;;
;; Its flow can't be followed (its file has errors, its labels name a flow or
;; a step there isn't, or several): where it is isn't known, nor whether a
;; step of yours comes before the merge.  It's told so, and to ask you where
;; the issue goes next, doing nothing with it before
;; (`agent-workspace--flow-problem-told').  An outcome that leads to such a
;; flow: the same of that outcome alone, the step's others as ever
;; (`agent-workspace--flow-others-told').
;;
;; An issue in no flow: nothing is said, its role's hands-to and returns-to
;; say (handover.el); in a project without flows, bd isn't even asked.  While
;; agents may not talk (`agent-workspace-agents-talk'), the outcomes that
;; hand work on are yours to follow: it tells you which, and its command.

;;; Code:

(require 'cl-lib)
(require 'map)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--bd-now "agent-workspace-issues")
(declare-function agent-workspace--flow-again-words "agent-workspace-flows")
(declare-function agent-workspace--flow-job "agent-workspace-flows")
(declare-function agent-workspace--flow-labelled "agent-workspace-flows")
(declare-function agent-workspace--flow-of "agent-workspace-flows")
(declare-function agent-workspace--flow-ways "agent-workspace-flows")
(declare-function agent-workspace--issue "agent-workspace-issues")
(declare-function agent-workspace--issue-role "agent-workspace-issues")
(declare-function agent-workspace--log-names "agent-workspace-log")
(declare-function agent-workspace--role-labels "agent-workspace-handover")
(declare-function agent-workspace-flow-problems "agent-workspace-flows")
(declare-function agent-workspace-flows "agent-workspace-flows")
(declare-function agent-workspace-issue-flow "agent-workspace-flows")
(declare-function agent-workspace--flow-done "agent-workspace-flows")
(declare-function agent-workspace-log-entries "agent-workspace-log")

;; ====== A STEP'S LABELS ======

(defun agent-workspace--flow-step-labels (project flow job)
  "The labels of an issue of PROJECT at FLOW's JOB: (ROLE-LABEL . STEP-LABEL).
ROLE-LABEL: its role's first, nil for a step of the user's or a workflow's.
STEP-LABEL: nil when ROLE-LABEL alone says it, FLOW having one step of that
role.  The ticket flow's build: (\"build\"), its publish: (\"review\" .
\"step:publish\")."
  (let* ((role (plist-get (agent-workspace--flow-job flow job) :role))
         (label (and role (not (equal role "user")) (car (agent-workspace--role-labels project role))))
         (alone (= 1 (seq-count (lambda (other) (equal (plist-get (cdr other) :role) role)) (plist-get flow :jobs)))))
    (cons label (unless (and label alone) (concat "step:" job)))))

(defun agent-workspace--flow-step-status (flow job)
  "The status of an issue that comes new to FLOW's JOB.
\"blocked\" at a step of the user's, nobody's until they act on it, else
\"open\"."
  (if (equal (plist-get (agent-workspace--flow-job flow job) :role) "user") "blocked" "open"))

(defun agent-workspace--flow-relabel-args (removed added)
  "Bd update's arguments for the labels REMOVED and ADDED, one of both left.
\(\"review\") and (\"build\"):
\(\"--remove-label\" \"review\" \"--add-label\" \"build\")."
  (append (mapcan (lambda (label) (list "--remove-label" label)) (seq-uniq (seq-difference removed added)))
          (mapcan (lambda (label) (list "--add-label" label)) added)))

(defun agent-workspace--flow-relabel (removed added)
  "Bd update's options for the labels REMOVED and ADDED, in words.
\(\"review\") and (\"build\"): \" --remove-label review --add-label build\"."
  (mapconcat (lambda (arg) (concat " " arg)) (agent-workspace--flow-relabel-args removed added) ""))

(defun agent-workspace--flow-pick-told (project role)
  "What's told of the label of an issue of PROJECT that comes to ROLE.
\"\" if ROLE has one, or none; else all of them, to pick from."
  (let ((labels (agent-workspace--role-labels project role)))
    (if (cdr labels)
        (format ", its label the one that fits of %s (the first is in the command)" (string-join labels ", "))
      "")))

(defun agent-workspace--flow-labels-had (project job role steps)
  "The labels of ROLE an issue of PROJECT had at JOB, by STEPS, the last time.
STEPS: `agent-workspace-issue-flow's.  Only those still ROLE's; nil if STEPS
don't say.  Filed as an incident, sent back to the investigator:
\(\"incident\")."
  (seq-intersection
   (plist-get (seq-find (lambda (step) (and (equal (plist-get step :job) job) (plist-get step :labels)))
                        (reverse steps))
              :labels)
   (agent-workspace--role-labels project role)))

;; ====== WHOSE A STEP WAS ======

(defun agent-workspace--flow-doer (project job role steps)
  "Who did JOB, of ROLE, by STEPS (`agent-workspace-issue-flow's), last.
The name the agent goes by now, if PROJECT's crew has it, of ROLE still;
`gone' if not; nil if STEPS don't say."
  (when-let* ((step (seq-find (lambda (step) (and (equal (plist-get step :job) job) (plist-get step :agent)))
                              (reverse steps))))
    (let* ((was (plist-get step :agent))
           (name (gethash was (agent-workspace--log-names (reverse (agent-workspace-log-entries project))) was))
           (agent (agent-workspace-agent name project)))
      (if (and agent
               (equal (agent-workspace-agent-role agent) role)
               (not (eq (agent-workspace-agent-state agent) 'home)))
          name
        'gone))))

;; ====== WHERE AN OUTCOME LEADS ======

(defun agent-workspace--flow-other-told (project id target)
  "How issue ID of PROJECT goes on as another, at TARGET, a (FLOW JOB).
That issue's labels, to file it or to find it filed, and its link."
  (pcase-let* ((`(,name ,job) target)
               (flow (cdr (assoc name (agent-workspace-flows project))))
               (`(,role . ,step) (agent-workspace--flow-step-labels project flow job))
               (labels (delq nil (list (concat "flow:" name) role step)))
               (status (agent-workspace--flow-step-status flow job)))
    (format "an issue at %s of the flow %s%s. Look first for one filed already (linked to %s, or bd list --label flow:%s). \
None: bd create --title \"...\" --description \"...\" --labels %s%s --deps related:%s. One there, not at that step yet: \
bd update OTHER%s --status %s, its other step: and role labels removed; linked to %s, if it isn't: \
bd dep add OTHER %s --type related"
            job name
            (agent-workspace--flow-pick-told project (plist-get (agent-workspace--flow-job flow job) :role))
            id name (string-join labels ",") (if (equal status "blocked") " --status blocked" "") id
            (agent-workspace--flow-relabel nil labels) status id id)))

(defun agent-workspace--flow-others-told (project id targets)
  "How issue ID of PROJECT goes on as others, at TARGETS, a (FLOW JOB) each.
How each is filed, then ID closed.  One of their flows can't be followed
\(its file has errors): its labels and its status aren't known, so why, and
to ask the user first, with no command."
  (if-let* ((problems (seq-uniq (seq-keep (pcase-lambda (`(,name . ,_))
                                            (cdr (agent-workspace--flow-of project (list (concat "flow:" name)))))
                                          targets))))
      (format "it goes on as %s, which can't be filed now: %s. Tell the user of the problem, and ask them how it goes on. \
Until they answer, file no issue for it and don't close this one."
              (mapconcat (pcase-lambda (`(,name ,job))
                           (format "an issue %s the flow %s" (if job (format "at %s of" job) "in") name))
                         targets " and ")
              (string-join problems "; "))
    (format "%s; then this one is finished: bd close %s --reason \"...\""
            (agent-workspace--flow-theirs
             (mapconcat (lambda (target) (concat "it goes on as " (agent-workspace--flow-other-told project id target)))
                        targets "; and "))
            id)))

(defun agent-workspace--flow-theirs (text)
  "TEXT, how work is handed on; while agents may not talk, the user's to do."
  (if agent-workspace-agents-talk text (concat "the user's to hand on, not yours: " text)))

(defun agent-workspace--flow-handed-told (id flow to doer back relabel pick)
  "How issue ID is handed on to FLOW's step TO, another's.
DOER: who did it (`agent-workspace--flow-doer'), when it's sent BACK.
RELABEL: bd update's options for its labels.  PICK: what's told of them
\(`agent-workspace--flow-pick-told')."
  (let* ((spec (agent-workspace--flow-job flow to))
         (role (plist-get spec :role)))
    (pcase-let ((`(,whose ,assignee)
                 (cond ((not role) (list (format "the workflow %s, which no agent takes" (plist-get spec :workflow)) "\"\""))
                       ((stringp doer) (list (format "%s, who did it" doer) doer))
                       ((eq doer 'gone) (list (format "the %ss (the one who did it isn't in the crew)" role) "\"\""))
                       (back (list (format "the %s who did it (its notes or bd history %s say who; --assignee \"\" if \
they aren't in the crew)" role id)
                                   "NAME"))
                       (t (list (format "the %ss" role) "\"\"")))))
      (agent-workspace--flow-theirs
       (format "to %s%s: bd update %s%s --status open --assignee %s --append-notes \"...\"%s"
               whose pick id relabel assignee (if role "" ". Tell the user that it waits for that workflow"))))))

;; What the agents are told (below) and what your key does (flow-move.el) are
;; both made from it: the two agree.
(defun agent-workspace--flow-target (project flow from to back steps)
  "What moves an issue of PROJECT from FLOW's step FROM to its step TO.
BACK: it's sent back there.  STEPS: its steps so far
\(`agent-workspace-issue-flow').  A plist:
:role, TO's (nil: a workflow's); :left, the step: label it leaves; :labels,
those of :role it gets, the ones it HAD there or its role's first; :had,
non-nil if it had them; :step, its new step: label; :doer, sent back, who
did TO (`agent-workspace--flow-doer').  Labels, lists of one or none.  From
the ticket flow's open to its build: (:role \"builder\"
:left (\"step:open\") :labels (\"build\") :had nil :step nil :doer nil)."
  (pcase-let* ((role (plist-get (agent-workspace--flow-job flow to) :role))
               (`(,label . ,step) (agent-workspace--flow-step-labels project flow to))
               (had (and back (agent-workspace--flow-labels-had project to role steps))))
    (list :role role
          :left (delq nil (list (cdr (agent-workspace--flow-step-labels project flow from))))
          :labels (or had (and label (list label)))
          :had had
          :step (and step (list step))
          :doer (and back role (not (equal role "user"))
                     (agent-workspace--flow-doer project to role steps)))))

(defun agent-workspace--flow-again-told (id flow job)
  "How issue ID's step JOB of FLOW is done again: its agent keeps the issue.
No label says it: the note does, so its first words are told."
  (let ((spec (agent-workspace--flow-job flow job)))
    (format "which %s, the issue still yours, the note's first words kept (they count the new round): \
bd update %s --append-notes \"%s: ...\""
            (cond ((equal (plist-get spec :role) "user") "you ask the user again")
                  ((plist-get spec :workflow) "the user runs again")
                  (t "you do again"))
            id (agent-workspace--flow-again-words job))))

(defun agent-workspace--flow-target-told (agent id flow from to back at)
  "How AGENT moves issue ID from FLOW's step FROM to its step TO: (TEXT . KEPT).
BACK: it's sent back there.  KEPT: non-nil if AGENT keeps the issue: TO is
FROM itself, the user's, or of the role that has it.  AT: as
`agent-workspace--flow-outcome-told' takes it."
  (pcase-let* ((project (agent-workspace-agent-project agent))
               (mine (plist-get at :mine))
               ((map :role :left :labels :had :step :doer)
                (agent-workspace--flow-target project flow from to back (plist-get at :steps)))
               (left (append left (plist-get at :stray)))
               (pick (if had "" (agent-workspace--flow-pick-told project role))))
    (cond
     ((equal from to) (cons (agent-workspace--flow-again-told id flow to) t))
     ((equal role "user")
      (cons (format "the user's step, the issue still yours: bd update %s%s" id
                    (agent-workspace--flow-relabel left step))
            t))
     ;; Not one sent back to the agent of its role that did it, another.
     ((and role (equal role (plist-get at :role))
           (or (not (stringp doer)) (equal doer (agent-workspace-agent-name agent))))
      ;; One of its role's on it already: that stays.
      (let ((has (seq-intersection mine (plist-get at :labels))))
        (cons (format "yours too, you keep the issue%s: bd update %s%s" (if has "" pick) id
                      (agent-workspace--flow-relabel left (append (unless has labels) step)))
              t)))
     (t (list (agent-workspace--flow-handed-told
               id flow to doer back
               (agent-workspace--flow-relabel (append mine left) (append labels step))
               pick))))))

(defun agent-workspace--flow-outcome-told (agent id flow from way at)
  "How AGENT follows WAY, an outcome of FLOW's step FROM, with issue ID.
WAY: one of `agent-workspace--flow-ways''.  AT: (:mine LABELS :role ROLE
:labels LABELS :stray LABELS :steps STEPS), the labels of the role that has
the issue, its name, the issue's own, those of them that are a step: label
its step doesn't need, and its steps so far.  (TEXT . KEPT): a line for each
step it leads to, and those of them where AGENT keeps the issue."
  (pcase-let ((`(,outcome ,does . ,targets) way))
    (pcase does
      ('end (list (format "\n- %s: the issue is finished: bd close %s --reason \"...\"" outcome id)))
      ('flow
       (list (format "\n- %s: %s" outcome
                     (agent-workspace--flow-others-told (agent-workspace-agent-project agent) id targets))))
      (_
       (let* ((back (eq does 'back))
              (told (mapcar (lambda (to) (cons to (agent-workspace--flow-target-told agent id flow from to back at)))
                            targets)))
         (cons (mapconcat (pcase-lambda (`(,to ,text . ,_))
                            (format "\n- %s: %s %s, %s" outcome (if back "back to" "on to") to text))
                          told "")
               (cl-loop for (to _ . kept) in told when kept collect to)))))))

;; ====== ITS STEPS, WHILE IT KEEPS THE ISSUE ======

(defun agent-workspace--flow-steps-told (agent issue flow at)
  "The steps of FLOW that AGENT goes through while it keeps ISSUE, told.
ISSUE: an issue plist.  AT: where it is (`agent-workspace-issue-flow').
The one it's at first, then those its outcomes lead to and it keeps."
  (let* ((project (agent-workspace-agent-project agent))
         (now (plist-get at :job))
         (labels (plist-get issue :labels))
         ;; Whose labels it has: its step's role's, else (a step of the
         ;; user's, a workflow's) the one its labels name.
         (role (or (let ((role (plist-get at :role))) (and (not (equal role "user")) role))
                   (agent-workspace--issue-role project labels)
                   (agent-workspace-agent-role agent)))
         (has (list :role role :mine (agent-workspace--role-labels project role) :labels labels
                    ;; Left on, it would still say this step at the next.
                    :stray (remove (cdr (agent-workspace--flow-step-labels project flow now))
                                   (seq-filter (lambda (label) (string-prefix-p "step:" label)) labels))
                    :steps (agent-workspace--flow-done at)))
         (queue (list now))
         (seen (list now))
         (told ""))
    (while queue
      (let* ((job (pop queue))
             (spec (agent-workspace--flow-job flow job))
             (first (equal job now)))
        (setq told
              (concat told "\n\n"
                      (cond
                       ((equal (plist-get spec :role) "user")
                        (format "%s, the user's step: ask them which outcome it is, keep the issue in progress and yours \
meanwhile, then follow the one they choose:" job))
                       ((plist-get spec :workflow)
                        (format "%s, a step of the workflow %s: ask the user to run it, then follow its outcome:" job
                                (plist-get spec :workflow)))
                       (t (format "%s, your step%s:" job (if first " now" " then"))))))
        (dolist (way (agent-workspace--flow-ways flow job))
          (pcase-let ((`(,text . ,kept) (agent-workspace--flow-outcome-told agent (plist-get issue :id) flow job way has)))
            (setq told (concat told text))
            (dolist (next kept)
              (unless (member next seen)
                (push next seen)
                (setq queue (append queue (list next)))))))))
    told))

(defun agent-workspace--flow-problem-told (problem)
  "What the agent of an issue whose flow can't be followed is told.
PROBLEM: why, `agent-workspace--flow-of's: \"step:paint: no such step in
ticket (build, review)\"."
  (format "Its flow can't be followed: %s. So where it is in the flow isn't known, nor whether the user approves the \
work before it's merged. Tell the user of the problem, and ask them where this issue goes next. Until they answer, \
merge nothing, close nothing and hand nothing on, whatever your role's instructions say."
          problem))

(defun agent-workspace--flow-told (agent issue events)
  "What AGENT is told of the flow ISSUE (an issue plist) is in, or nil.
EVENTS: its history, bd's JSON.  nil in no flow; its flow that can't be
followed, that's said (`agent-workspace--flow-problem-told')."
  (let* ((project (agent-workspace-agent-project agent))
         (at (agent-workspace-issue-flow project issue :events events))
         (name (plist-get at :flow))
         (job (plist-get at :job)))
    (cond
     ((plist-get at :problem) (agent-workspace--flow-problem-told (plist-get at :problem)))
     ((not name) nil)
     ((not job)
      (format "It's in the flow %s, at none of its steps (%s): ask the user which it's at, of %s."
              name (plist-get at :off)
              (string-join (mapcar #'car (plist-get (cdr (assoc name (agent-workspace-flows project))) :jobs)) ", ")))
     (t
      (concat
       (format "It's in the flow %s, at its step %s%s. The flow says where it goes next, whatever your role's instructions \
say of that: when a step is done, follow the outcome it had, with its command (its notes: what the next one needs). \
Do only the work of the step it's at: what's a later step's (the merge, say) waits until the issue is there, even \
where your role's instructions do it without asking."
               name job
               (if (plist-get at :guess)
                   " (a guess: your role has several there, and no step: label says which; ask the user if it can't be)"
                 ""))
       (agent-workspace--flow-steps-told agent issue (cdr (assoc name (agent-workspace-flows project))) at)
       "\n\n"
       (if agent-workspace-agents-talk
           (format "Once it's handed on or closed, tell the user, and end your turn: the first free agent of the next role \
takes it. If the crew has none (%s status says who is in it), say so: it waits for one." agent-workspace-command)
         "Hand nothing on to other agents: at an outcome that's the user's to hand on, leave the issue's labels, status \
and assignee as they are, tell the user which outcome it is, who is next and its command, and end your turn."))))))

;; ====== IN THE ISSUE'S PROMPT ======

(defun agent-workspace--flow-bd (project actor &rest args)
  "Bd's JSON for ARGS, run in PROJECT and waited for, or `error'.
ACTOR: the agent's name it's run as; nil, you.  nil without bd or Beads
there."
  (pcase (agent-workspace--bd-now project actor args)
    ('nil nil)
    (`(0 . ,output)
     (condition-case nil
         (json-parse-string output :object-type 'alist :array-type 'list :null-object nil :false-object nil)
       (json-error 'error)))
    (_ 'error)))

(defun agent-workspace--flow-now (agent id &optional held)
  "What AGENT is told of the flow issue ID is in now, or nil.
HELD: nil too if the issue is no longer AGENT's (closed, or bd says it's
another's or nobody's).  Its labels and its history are asked of bd now,
only in a project with flows (files with errors too), its history only if
it's in one.  bd not saying: that's said."
  (let* ((project (agent-workspace-agent-project agent))
         (name (agent-workspace-agent-name agent))
         (flows (or (agent-workspace-flows project) (agent-workspace-flow-problems project)))
         (shown (and flows (agent-workspace--flow-bd project name "show" id "--json")))
         (issue (and (consp shown) (agent-workspace--issue (car shown)))))
    (cond
     ((eq shown 'error)
      (format "Its labels couldn't be read (bd show %s): if it has a flow: label, ask the user where it goes next \
before you hand it on." id))
     ((and issue
           (agent-workspace--flow-labelled (plist-get issue :labels) "flow")
           (or (not held)
               (and (equal (plist-get issue :assignee) name)
                    (not (eq (plist-get issue :status) 'closed)))))
      (let ((events (agent-workspace--flow-bd project name "history" id "--events" "--json")))
        (agent-workspace--flow-told agent issue (and (consp events) events)))))))

(defun agent-workspace--flow-prompt (agent id)
  "What issue ID's prompt to AGENT adds: its flow, or \"\"."
  (if-let* ((told (agent-workspace--flow-now agent id)))
      (concat "\n\n" told)
    ""))

;; ====== AS ITS SESSION STARTS AGAIN ======

(defun agent-workspace--flow-context (agent)
  "Where the issue AGENT holds is in its flow, as its session starts, or nil.
Its session started again (r, woken, moved): the message that gave it the
issue went with the one before.  nil when that message comes next
\(`agent-workspace--issue-prompt-follows').  In
`agent-workspace-context-functions', after how it hands on."
  (when-let* (((not agent-workspace--issue-prompt-follows))
              (id (agent-workspace-agent-issue agent))
              (told (agent-workspace--flow-now agent id t)))
    (let ((title (agent-workspace-agent-issue-title agent)))
      (format "You hold the issue %s already, as this session starts: no message gives it to you again, so this says \
what that one would. Start nothing on it by yourself: go on with it when you're asked to.\n\n%s"
              (if title (format "%s (%s)" id title) id) told))))

(provide 'agent-workspace-flow-prompt)

;;; agent-workspace-flow-prompt.el ends here
