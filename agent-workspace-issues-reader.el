;;; agent-workspace-issues-reader.el --- An issue, read below the list or in the stage's place  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yorgos S.

;; Author: Yorgos S.  <https://github.com/smyrgeorge>
;; Assisted-by: Claude:claude-opus-5-5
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

;; An issue of the crew's, read below the issue list or in the stage's place.
;; RET on an issue in the list (a click on its id too) shows it below the
;; list, between it and the minimap, its share of the column
;; (`agent-workspace-issue-view-share'), the stage as it was; q closes it,
;; the list getting its rows back.  o moves it to the stage's place, as b
;; shows the branches (the list and the minimap staying, the agents going on
;; working), and back: the issues opened after it are read where it
;; was moved to.  `agent-workspace-issue-view-place' says where the first is
;; read.  In the stage's place, q gives the stage back.  Its buffer killed
;; (`kill-buffer') closes it as q does, in either place.
;;
;; While it's shown, in either place, the list's cursor moving onto another
;; issue (j, k) shows that one, as a mail reader does; n and p there go to
;; the next or the previous issue in the list's order; l and r back and
;; forward through the links followed, as in help.
;;
;; Its header line has the issue's number alone, in view as it scrolls (and
;; a ⟳ while it's fetched).  Its text starts with the title, in full; then
;; its status (at a step of yours, that it waits for you there), type and
;; priority, its labels (the one saying which role it's for coloured and
;; named), who holds it and what they're doing now, the roles it went through
;; (from bd's history of its labels), its epic's progress.  Then its
;; sections, each folding with TAB: its steps in its flow, in place of the
;; roles' line, if it's in one
;; (issues-reader-flow.el), and the issues its work came from and led to
;; (flow-chain.el); its description, design, acceptance criteria (as
;; checkboxes, counted) and notes, as Markdown (Agent UI's), about 80
;; columns wide; an epic's children; its story (bd's events, its notes split
;; at each "NAME, DATE:", its comments, in time order); its branch; its
;; links.  In the text, an issue's id opens it here, a commit Magit,
;; path:line the file at its line, a URL the browser.
;;
;; c comments on it, t gives it to an agent, # asks the lead about it, e
;; edits it (`agent-workspace-issue-edit-function'), d its branch's changes.
;; The reader itself is read-only.  Fetched (bd, in the background, its
;; answers drawn as they come) as it's shown, again as the list is fetched
;; again while it's shown, and on gr; an issue seen before drawn at once from
;; what was last fetched.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'map)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-app-look)
(require 'agent-workspace-issues)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace-agent-folder "agent-workspace-worktree-borrow")
(declare-function agent-workspace--branch-counts "agent-workspace-worktree-branches")
(declare-function agent-workspace--branch-merges "agent-workspace-worktree-branches")
(declare-function agent-workspace--branch-tips "agent-workspace-worktree-branches")
(declare-function agent-workspace--git-lines "agent-workspace-worktree")
(declare-function agent-workspace-main-branch "agent-workspace-worktree")
(declare-function agent-workspace-review-branch "agent-workspace-worktree")
(declare-function agent-workspace-label-role "agent-workspace-handover")
(declare-function agent-workspace-hands-to "agent-workspace-handover")
(declare-function agent-workspace--project-role "agent-workspace-roles")
(declare-function agent-workspace-activity-where "agent-workspace-minimap-activity")
(declare-function agent-workspace--hand-buttons "agent-workspace-hands")
(declare-function agent-workspace-room-compose "agent-workspace-room")
(declare-function agent-workspace--minimap-window "agent-workspace-minimap")
(declare-function agent-workspace--minimap-size "agent-workspace-minimap")
(declare-function agent-workspace--chain-read-due "agent-workspace-flow-chain")
(declare-function agent-workspace--chain-section "agent-workspace-flow-chain")
(defvar agent-workspace--chain-due)
(declare-function agent-workspace--reader-flow-again "agent-workspace-issues-reader-flow")
(declare-function agent-workspace--reader-flow-fetched "agent-workspace-issues-reader-flow")
(declare-function agent-workspace--flow-missing "agent-workspace-flows")
(declare-function agent-workspace--flow-move-blockers "agent-workspace-flow-move")
(declare-function agent-workspace--flow-yours "agent-workspace-flows")
(declare-function agent-workspace--reader-flow-section "agent-workspace-issues-reader-flow")

(declare-function agent-ui-render "agent-ui-core")
(declare-function agent-ui-context "agent-ui-core")
(declare-function agent-ui-wrap "agent-ui-core")
(declare-function magit-show-commit "ext:magit-diff")

;; ====== VARIABLES ======

(defcustom agent-workspace-issue-edit-function nil
  "Called with an issue's id and its project's folder to edit the issue.

Called with an issue's id (\"proj-a1b\") and its project's folder to
edit the issue: e in the issue reader, which only reads it.  Your issue
tracker's view of it, an editor of its fields...  nil: e says how to set
it."
  :type '(choice (const :tag "None" nil) function)
  :group 'agent-workspace)

(defcustom agent-workspace-issue-view-place 'below
  "Where an issue opened with RET in the issue list is read first.

Where an issue opened with RET (a click on its id) in the issue list is read
first: `below' the list, between it and the minimap, the stage as it
was; `stage', in the stage's place, as b shows the branches.  o there
moves it to the other place, where the issues opened after it are read
too, while the app is open.  Below the list without room for it (a
frame too low), in the stage's place."
  :type '(choice (const :tag "Below the issue list" below)
                 (const :tag "In the stage's place" stage))
  :group 'agent-workspace)

(defcustom agent-workspace-issue-view-share 0.4
  "The share of the app's left column an issue read below the list takes.

The share of the app's left column (the issue list, the minimap under
it) an issue read below the list takes, between them, a fraction: 0.4,
15 rows of 38.  Less if the list would keep fewer than 10 rows; a
longer issue scrolls."
  :type 'number
  :group 'agent-workspace)

(defconst agent-workspace--reader-least-rows 10
  "The rows the issue list keeps, an issue read below it.")

(defconst agent-workspace--reader-width 80
  "The columns the reader's text takes at most: a reading width.")

(defconst agent-workspace--reader-folded-first '(branch links)
  "The reader's sections folded as it's first shown, each to its heading.")

(defconst agent-workspace--reader-statuses
  '(("open" "○" nil "open") ("in_progress" "◐" warning "in progress") ("blocked" "⊘" error "blocked")
    ("closed" "✓" success "closed") ("deferred" "◷" shadow "deferred"))
  "How an issue's status is drawn: ((STATUS GLYPH FACE WORDS)...), STATUS bd's.")

(defconst agent-workspace--reader-priorities
  '((0 "critical" error) (1 "high" warning) (2 "medium" nil) (3 "low" shadow) (4 "backlog" shadow))
  "How an issue's priority is drawn: ((PRIORITY WORDS FACE)...), as bd names them.")

(defvar agent-workspace-reader-mode-map (make-sparse-keymap)
  "Keys in the issue reader (set in agent-workspace-app-keys.el).")

(defvar agent-workspace-reader-link-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mouse-1] #'agent-workspace-reader-click)
    (define-key map [mouse-2] #'agent-workspace-reader-click)
    map)
  "Keys on a link in the issue reader: a click follows it.")

(defvar-local agent-workspace--reader-project nil "In the reader: its project.")
(defvar-local agent-workspace--reader-id nil
  "In the reader: the issue it shows, its id in full (\"doom-pbk.196\").")
(defvar-local agent-workspace--reader-data nil
  "In the reader: its issue as fetched, a plist.
:issue, bd show's alist (its comments with it); :events, bd history's
events; :dependents, the issues that depend on it (bd dep list --direction
up); :epic, its epic's progress (:id :title :done :total); :branch, its
branch (see `agent-workspace--reader-branch').  Each `error' when bd
didn't answer; nil until it's come.  :flow, where it is in its flow, once
all of them have (`agent-workspace--reader-flow-fetched').")
(defvar-local agent-workspace--reader-fetch nil
  "In the reader: the fetch running, a plist: :id, :processes, :left.")
(defvar-local agent-workspace--reader-cache nil
  "In the reader: the issues it fetched, a table of id to data.
What it draws at once for one shown again, before fetching it anew.")
(defvar-local agent-workspace--reader-came-from nil
  "In the reader: what q goes back to, (VIEW . BUFFER):
the app's view RET came from, the buffer the cursor was in.")
(defvar-local agent-workspace--reader-where nil
  "In the reader: where o moved it, `below' the list or `stage'.
The issues opened after it read there too.  nil until o moves it: where
`agent-workspace-issue-view-place' says
\(`agent-workspace--reader-wants-below').")
(defvar-local agent-workspace--reader-below nil
  "In the reader: non-nil while it's open below the issue list.
In the stage's place, its app's view says so (`reader').")
(defvar-local agent-workspace--reader-back nil
  "In the reader: the issues l goes back to, the last first (their ids).")
(defvar-local agent-workspace--reader-forward nil
  "In the reader: the issues r goes forward to, the next first (their ids).")
(defvar-local agent-workspace--reader-folded nil
  "In the reader: its sections folded (`branch', `links'...).
Kept across issues.")
(defvar-local agent-workspace--reader-drawn nil
  "In the reader: the id of the issue last drawn.")
(defvar-local agent-workspace--reader-seek nil
  "In the reader: where its cursor goes once it's drawn, (ID . SECTION).
Issue ID's SECTION (`flow'), not drawn before its fetch is in; nil: none.")
(defvar-local agent-workspace--reader-soon nil
  "In the reader: its fetch to come (a timer), as the list's cursor moves.")

(define-derived-mode agent-workspace-reader-mode special-mode "Issue"
  "An issue of a crew's, read below its issue list or in the stage's place."
  (buffer-disable-undo)
  (setq-local truncate-lines t
              mode-line-format nil
              tab-line-exclude t
              cursor-in-non-selected-windows nil
              agent-workspace--reader-folded (copy-sequence agent-workspace--reader-folded-first)
              agent-workspace--reader-cache (make-hash-table :test #'equal)
              header-line-format '(:eval (agent-workspace--reader-header)))
  (add-hook 'kill-buffer-hook #'agent-workspace--reader-killed-h nil t))

(defun agent-workspace--reader-find (project)
  "PROJECT's issue reader, if it's been made."
  (let ((root (agent-workspace--root project)))
    (seq-find (lambda (buffer) (equal (buffer-local-value 'agent-workspace--reader-project buffer) root))
              (agent-workspace--app-buffers project))))

(defun agent-workspace--reader-buffer (project)
  "PROJECT's issue reader (made the first time)."
  (or (agent-workspace--reader-find project)
      (let ((root (agent-workspace--root project)))
        (with-current-buffer (generate-new-buffer
                              (format "*issue · %s*" (file-name-nondirectory (directory-file-name root))))
          (agent-workspace-reader-mode)
          (setq agent-workspace--reader-project root
                default-directory root)
          (agent-workspace--app-buffer-add project (current-buffer))
          (current-buffer)))))

(defun agent-workspace--reader-shown (project)
  "PROJECT's issue reader, if it's shown, in a window.
Below the list, or in the stage's place (its app's view)."
  (when-let* ((app (agent-workspace--app project))
              (buffer (agent-workspace--reader-find project))
              ((or (eq (agent-workspace--app-view app) 'reader)
                   (buffer-local-value 'agent-workspace--reader-below buffer)))
              ((get-buffer-window buffer t)))
    buffer))

(defun agent-workspace--reader-issue ()
  "The reader's issue as bd show has it (an alist), or nil before it's come."
  (let ((issue (plist-get agent-workspace--reader-data :issue)))
    (and (consp issue) issue)))

;; ====== FETCHING ======

(defun agent-workspace--reader-one (json)
  "The issue in bd show's JSON: a list of one, or the issue alone; nil."
  (and (consp json) (consp (car json)) (if (consp (caar json)) (car json) json)))

(defun agent-workspace--reader-stop ()
  "The current buffer's fetch stopped (the reader's), its answers unused."
  (when (timerp agent-workspace--reader-soon)
    (cancel-timer agent-workspace--reader-soon))
  (setq agent-workspace--reader-soon nil)
  (when-let* ((fetch agent-workspace--reader-fetch))
    (setq agent-workspace--reader-fetch nil)
    (dolist (process (plist-get fetch :processes))
      (when (process-live-p process) (delete-process process)))))

(defun agent-workspace--reader-branch-p (branch id)
  "Non-nil if BRANCH is issue ID's: TYPE/ID or TYPE/ID-WORDS, not agent/NAME.
\"fix/proj-18-lexer\" is proj-18's, not proj-1's nor proj-18.2's."
  (and (not (string-prefix-p "agent/" branch))
       (string-match-p (concat "\\`[^/]+/" (regexp-quote id) "\\(?:-\\|\\'\\)") branch)))

(defun agent-workspace--reader-branch (project id)
  "PROJECT's branch for issue ID and how it stands, or nil: none.
A plist: :branch its name, :main the main checkout's branch, :ahead and
:behind its commits main hasn't and main's it hasn't, :merges
\(`cleanly', `conflicts', nil: unknown, or nothing to merge), :commits
its first 10 main hasn't, as git log --oneline has them."
  (let ((default-directory project))
    (when-let* ((branch (car (seq-find (lambda (tip) (agent-workspace--reader-branch-p (car tip) id))
                                       (agent-workspace--branch-tips project)))))
      (let* ((main (agent-workspace-main-branch project))
             (counts (agent-workspace--branch-counts project main branch)))
        (list :branch branch :main main :ahead (car counts) :behind (cdr counts)
              :merges (and counts (> (car counts) 0) (agent-workspace--branch-merges project main branch))
              :commits (agent-workspace--git-lines "log" "--oneline" "-n" "10" (concat main ".." branch)))))))

(defun agent-workspace--reader-epic-of (project issue)
  "ISSUE's epic, as (ID . TITLE), or nil.
Its parent, if that's an epic (bd show's dependencies say); else its
nearest open epic, as PROJECT's issue list knows it."
  (or (when-let* ((parent (seq-find (lambda (dep) (equal (alist-get 'dependency_type dep) "parent-child"))
                                    (alist-get 'dependencies issue)))
                  ((equal (alist-get 'issue_type parent) "epic")))
        (cons (alist-get 'id parent) (alist-get 'title parent)))
      (when-let* ((data (buffer-local-value 'agent-workspace--issues-data (agent-workspace--issues-buffer project)))
                  (epic (agent-workspace--issue-epic
                         (agent-workspace--issue issue)
                         (seq-remove (lambda (other) (eq (plist-get other :status) 'closed))
                                     (plist-get data :issues)))))
        (cons (plist-get epic :id) (plist-get epic :title)))))

(defun agent-workspace--reader-answer (data key json)
  "DATA (see `agent-workspace--reader-data') with bd's answer for KEY, JSON.
A copy.  :issue, the issue in bd show's JSON
\(`agent-workspace--reader-one').  bd failing (JSON `error': its database
locked by another bd, the coordinator's or an agent's), what DATA
had for KEY kept, if it had it; else `error'."
  (let ((value (if (and (eq key :issue) (not (eq json 'error)))
                   (or (agent-workspace--reader-one json) 'error)
                 json))
        (had (plist-get data key)))
    (plist-put (copy-sequence data) key (if (and (eq value 'error) had (not (eq had 'error))) had value))))

(defun agent-workspace--reader-fetch-now (buffer)
  "BUFFER's issue fetched (the reader's): bd, in the background.
bd show (its comments too), its history and the issues depending on it,
at once, then its epic's progress; each drawn as it comes.  Its branch
worked out (git) as it starts.  What it had before stays till then."
  (with-current-buffer buffer
    (agent-workspace--reader-stop)
    (let* ((project agent-workspace--reader-project)
           (id agent-workspace--reader-id)
           (fetch (list :id id :processes nil :left 3)))
      (setq agent-workspace--reader-fetch fetch)
      (cl-labels ((got (key)
                    (lambda (json)
                      (when (and (buffer-live-p buffer)
                                 (eq (buffer-local-value 'agent-workspace--reader-fetch buffer) fetch))
                        (with-current-buffer buffer
                          (setq agent-workspace--reader-data
                                (agent-workspace--reader-answer agent-workspace--reader-data key json))
                          (let ((value (plist-get agent-workspace--reader-data key)))
                            (when (eq key :issue)
                              (got-epic value))
                            (when (= (cl-decf (plist-get fetch :left)) 0)
                              (setq agent-workspace--reader-fetch nil
                                    agent-workspace--reader-data
                                    (agent-workspace--reader-flow-fetched buffer project id
                                                                          agent-workspace--reader-data))
                              (when (> (hash-table-count agent-workspace--reader-cache) 100)
                                (clrhash agent-workspace--reader-cache))
                              (puthash id agent-workspace--reader-data agent-workspace--reader-cache)
                              ;; Read as it's drawn, if it's shown.
                              (setq agent-workspace--chain-due id))
                            (agent-workspace--reader-draw buffer)
                            (force-mode-line-update))))))
                  (got-epic (issue)
                    ;; Its epic's progress: counted by bd, its children by status.
                    (if-let* (((consp issue))
                              (epic (agent-workspace--reader-epic-of project issue)))
                        (progn
                          (cl-incf (plist-get fetch :left))
                          (push (agent-workspace--bd
                                 project (list "count" "--parent" (car epic) "--by-status" "--json")
                                 (lambda (json)
                                   (funcall (got :epic)
                                            (if (not (consp json))
                                                'error
                                              (list :id (car epic) :title (cdr epic)
                                                       :total (or (alist-get 'total json) 0)
                                                       :done (or (alist-get 'count (seq-find (lambda (group) (equal (alist-get 'group group) "closed"))
                                                                                             (alist-get 'groups json)))
                                                                 0))))))
                                (plist-get fetch :processes)))
                      (setq agent-workspace--reader-data (plist-put agent-workspace--reader-data :epic nil)))))
        (plist-put fetch :processes
                   (list (agent-workspace--bd project (list "show" id "--include-comments" "--json") (got :issue))
                         (agent-workspace--bd project (list "history" id "--events" "--json") (got :events))
                         (agent-workspace--bd project (list "dep" "list" id "--direction" "up" "--json")
                                              (got :dependents)))))
      (setq agent-workspace--reader-data
            (plist-put (copy-sequence agent-workspace--reader-data) :branch
                       (with-demoted-errors "Its branch: %S" (agent-workspace--reader-branch project id))))
      (force-mode-line-update))))

(defun agent-workspace--reader-fetch-soon (buffer)
  "BUFFER's issue fetched in a moment (the list's cursor moving: once)."
  (with-current-buffer buffer
    (agent-workspace--reader-stop)
    (setq agent-workspace--reader-soon
          (run-at-time 0.2 nil (lambda ()
                                 (when (buffer-live-p buffer)
                                   (with-current-buffer buffer
                                     (setq agent-workspace--reader-soon nil))
                                   (agent-workspace--reader-fetch-now buffer)))))))

(defun agent-workspace--reader-fetched-h (project data)
  "PROJECT's issues just fetched (DATA): its reader's issue too, if it's shown.
In `agent-workspace-issues-fetched-functions'."
  (when-let* (((not (plist-get data :error)))
              (buffer (agent-workspace--reader-shown project))
              ((buffer-local-value 'agent-workspace--reader-id buffer))
              ((not (buffer-local-value 'agent-workspace--reader-soon buffer))))
    (agent-workspace--reader-fetch-now buffer)))

;; ====== ITS PARTS ======

(defun agent-workspace--reader-time (string)
  "STRING, a time as bd writes it (ISO 8601), as a `float-time'; nil if none."
  (and (stringp string) (not (string-empty-p string))
       (condition-case nil (float-time (date-to-time string)) (error nil))))

(defun agent-workspace--reader-ago (time)
  "How long ago TIME (a `float-time') was: \"now\", \"5m\", \"2h\", \"3d\"."
  (let ((m (floor (- (float-time) time) 60)))
    (cond ((< m 1) "now") ((< m 60) (format "%dm" m)) ((< m 1440) (format "%dh" (/ m 60)))
          (t (format "%dd" (/ m 1440))))))

(defun agent-workspace--reader-prefix (project &optional id)
  "PROJECT's issue prefix (\"doom-\"), as its list has it; nil before bd said.
ID: else ID's own (\"proj-\" for \"proj-a1b\"), to find its project's
ids in a text."
  (or (buffer-local-value 'agent-workspace--issues-prefix (agent-workspace--issues-buffer project))
      (and id (string-match "\\`\\(.*-\\)[^-]*\\'" id) (match-string 1 id))))

(defun agent-workspace--reader-link (text kind target)
  "TEXT as a link: RET or a click on it follows it.
KIND `issue' (TARGET its id: shown here), `commit' (a hash: Magit),
`file' ((FILE . LINE)), `url'."
  (let ((text (copy-sequence text)))
    (add-face-text-property 0 (length text) 'link nil text)
    (add-text-properties 0 (length text)
                         (list 'agent-workspace-reader-link (cons kind target)
                               'mouse-face 'highlight
                               'keymap agent-workspace-reader-link-map
                               'help-echo (pcase kind
                                            ('issue (format "RET: %s, here" target))
                                            ('commit (format "RET: commit %s" target))
                                            ('file (format "RET: %s at line %s" (car target) (cdr target)))
                                            (_ (format "RET: %s, in the browser" target))))
                         text)
    text))

(defun agent-workspace--reader-status (status)
  "STATUS (bd's) as drawn: (GLYPH FACE WORDS)."
  (or (cdr (assoc status agent-workspace--reader-statuses))
      (list "·" 'shadow (string-replace "_" " " (or status "")))))

(defun agent-workspace--reader-status-glyph (status)
  "STATUS's glyph (bd's \"in_progress\": ◐), in its colour."
  (pcase-let ((`(,glyph ,face ,_) (agent-workspace--reader-status status)))
    (if face (propertize glyph 'face face) glyph)))

(defun agent-workspace--reader-chip (text &optional face)
  "TEXT as a chip, [TEXT], in FACE."
  (let ((chip (concat "[" text "]")))
    (if face (propertize chip 'face face) chip)))

(defun agent-workspace--reader-yours (project issue)
  "The step of yours ISSUE of PROJECT (bd show's alist) waits for you at.
nil if it's at none, or an agent has it, or another open issue blocks it."
  (when-let* (((member (alist-get 'status issue) '("open" "blocked")))
              (step (agent-workspace--flow-yours project (agent-workspace--issue issue)
                                                 (agent-workspace--flow-move-blockers issue)))
              ((stringp step)))
    step))

(defun agent-workspace--reader-badges (project issue)
  "ISSUE of PROJECT's badges (bd show's alist): status, type, priority, chips.
\"[◐ in progress] [◆ feature] [P1 high]\"; at a step of yours, that in
place of bd's status: \"[◆ waits for you, at approve]\"."
  (let* ((type (alist-get 'issue_type issue))
         (status (alist-get 'status issue))
         (yours (agent-workspace--reader-yours project issue))
         (priority (alist-get 'priority issue))
         (named (assq priority agent-workspace--reader-priorities)))
    (string-join
     (delq nil
           (list (and status
                      (pcase-let ((`(,glyph ,face ,words)
                                   (if yours
                                       (list "◆" 'warning (concat "waits for you, at " yours))
                                     (agent-workspace--reader-status status))))
                        (agent-workspace--reader-chip (concat glyph " " words) face)))
                 (and type (agent-workspace--reader-chip
                            (concat (agent-workspace-type-glyph type) " " type)
                            (nth 2 (agent-workspace--type-look type))))
                 (and (numberp priority)
                      (agent-workspace--reader-chip (format "P%d %s" priority (or (nth 1 named) ""))
                                                    (nth 2 named)))))
     " ")))

(defun agent-workspace--reader-header ()
  "The reader's header line: its issue's number, ⟳ while it's fetched.
The number as the issue list has it (\"pbk.196\"); the rest about the
issue is in the text."
  (when-let* ((id agent-workspace--reader-id))
    (agent-workspace--percent-escaped
     (concat " "
             (propertize (agent-workspace--short-id
                          id (agent-workspace--reader-prefix agent-workspace--reader-project))
                         'face 'shadow)
             (when (or agent-workspace--reader-fetch agent-workspace--reader-soon)
               (propertize "  ⟳" 'face 'shadow))))))

(defun agent-workspace--reader-title (issue width)
  "ISSUE's title in full, bold, wrapped to WIDTH.
Its rows after the first indented as the text is."
  (propertize (string-replace "\n" "\n " (agent-ui-wrap (or (alist-get 'title issue) "") (- width 1)))
              'face 'bold))

(defun agent-workspace--reader-labels (project issue)
  "ISSUE's labels as chips, the one of PROJECT's roles named.
The one saying which of PROJECT's roles it's for in that role's colour,
named (\"[agent-workspace · for the maintainers]\"); the others dimmed.
nil without labels."
  (when-let* ((labels (alist-get 'labels issue)))
    (mapconcat (lambda (label)
                 (if-let* ((role (agent-workspace-label-role project label)))
                     (let ((colour (plist-get (agent-workspace--project-role project role) :colour)))
                       (agent-workspace--reader-chip
                        (format "%s · for the %ss" label role)
                        (if colour
                            (list (list :foreground (face-foreground (agent-workspace--seen-colour-face colour) nil t))
                                  'bold)
                          'bold)))
                   (agent-workspace--reader-chip label 'shadow)))
               labels " ")))

(defun agent-workspace--reader-holder (project issue)
  "Who holds ISSUE and what they're doing now, a line; nil: nobody.
An agent of PROJECT's crew: its avatar, name and role, its state (a
raised hand with its buttons), where it is in its turn, its turn's time.
Anyone else: their name, since when.  A closed issue: who closed it,
when."
  (let* ((plist (agent-workspace--issue issue))
         (id (alist-get 'id issue))
         (status (alist-get 'status issue))
         (agent (and (not (equal status "closed")) (agent-workspace--issue-agent project plist)))
         (sep (propertize " · " 'face 'shadow)))
    (cond
     ((equal status "closed")
      (concat (propertize "✓ closed" 'face 'success)
              (if-let* ((who (alist-get 'assignee issue))) (concat " by " who) "")
              (if-let* ((time (agent-workspace--reader-time (alist-get 'closed_at issue))))
                  (concat sep (agent-workspace--reader-ago time) " ago")
                "")))
     (agent
      (let* ((state (agent-workspace-agent-state agent))
             (where (and (eq state 'working) (agent-workspace-activity-where agent)))
             (time (agent-workspace-time agent)))
        (concat (agent-workspace-agent-avatar agent) " " (agent-workspace-agent-name-text agent)
                sep (propertize (agent-workspace-role-text agent) 'face 'shadow) "  "
                (agent-workspace-state-glyph agent) " "
                (if (and (eq state 'working) (equal (agent-workspace-agent-issue agent) id))
                    "working"
                  (agent-workspace-state-text agent))
                (if where
                    (concat sep (agent-workspace--reader-link (format "%s:%s" (car where) (or (cdr where) 1))
                                                              'file (cons (expand-file-name (car where)
                                                                                            (agent-workspace-agent-folder agent))
                                                                          (or (cdr where) 1))))
                  "")
                (if time (concat sep time) "")
                (if (eq state 'hand)
                    (concat "  " (agent-workspace--hand-buttons
                                  agent (agent-workspace--ask-key (agent-workspace-agent-ask agent))))
                  ""))))
     ((when-let* ((who (alist-get 'assignee issue)) ((not (string-empty-p who))))
        (concat (propertize "◐ " 'face 'warning) "held by " (propertize who 'face 'bold)
                (if-let* ((time (agent-workspace--reader-time (alist-get 'started_at issue))))
                    (concat sep (agent-workspace--reader-ago time))
                  "")))))))

(defun agent-workspace--reader-label-events (events)
  "EVENTS' label changes, oldest first: ((ADDED . LABEL)...).
ADDED non-nil for one added, nil for one taken off."
  (delq nil (mapcar (lambda (event)
                      (when-let* ((comment (alist-get 'comment event))
                                  ((stringp comment))
                                  ((string-match "\\`\\(Added\\|Removed\\) label: \\(.+\\)\\'" comment)))
                        (cons (equal (match-string 1 comment) "Added") (match-string 2 comment))))
                    (agent-workspace--reader-by-time events))))

(defun agent-workspace--reader-by-time (events)
  "EVENTS (bd history's) oldest first.
Those at one time as bd listed them, oldest first too (bd lists the
newest first)."
  (seq-sort-by (lambda (event) (or (agent-workspace--reader-time (alist-get 'created_at event)) 0))
               #'< (reverse events)))

(defun agent-workspace--reader-trail (project issue events)
  "The roles ISSUE went through, from EVENTS (its labels' changes), a line;
nil if none of PROJECT's roles had it.
\"investigator ✓ ─▶ maintainer ● ─▶ tester ○ ─▶ closed ○\": each role
whose label it was given, in order; the one it's for now ●; where its
role hands it on next (the crew's first of its hands-to), then closed,
○; closed, every one ✓."
  (let* ((closed (equal (alist-get 'status issue) "closed"))
         (labels (alist-get 'labels issue))
         (now (seq-some (lambda (label) (agent-workspace-label-role project label)) labels))
         (roles nil))
    (when (consp events)
      (pcase-dolist (`(,added . ,label) (agent-workspace--reader-label-events events))
        (when-let* ((added)
                    (role (agent-workspace-label-role project label))
                    ((not (equal role (car roles)))))
          (push role roles))))
    (when (and now (not (equal now (car roles))))
      (push now roles))
    (when roles
      (let* ((roles (nreverse roles))
             (next (and now (not closed) (car (agent-workspace-hands-to project now))))
             (arrow (propertize " ─▶ " 'face 'shadow))
             (done (propertize "✓" 'face 'success))
             (to-come (propertize "○" 'face 'shadow)))
        (concat
         (string-join (cl-loop for (role . more) on roles
                               collect (concat role " " (if (and (not more) (equal role now) (not closed))
                                                            (propertize "●" 'face 'warning)
                                                          done)))
                      arrow)
         (if next (concat arrow (propertize next 'face 'shadow) " " to-come) "")
         arrow (if closed (concat "closed " done) (concat (propertize "closed" 'face 'shadow) " " to-come)))))))

(defun agent-workspace--reader-bar (done total)
  "DONE of TOTAL as a bar of 6 cells and words: \"▰▰▰▱▱▱ 12 of 30\"."
  (let ((cells (if (> total 0) (round (* 6.0 done) total) 0)))
    (concat (propertize (make-string cells ?▰) 'face 'success)
            (propertize (make-string (- 6 cells) ?▱) 'face 'shadow)
            (format " %d of %d" done total))))

(defun agent-workspace--reader-epic-line (project data prefix)
  "DATA's epic and its progress, a line; nil without one.
\"epic pbk  Agent workspace: enhancements  ▰▰▰▱▱▱ 12 of 30\", its id
a link, without PROJECT's issue PREFIX."
  (ignore project)
  (when-let* ((epic (plist-get data :epic))
              ((consp epic)))
    (concat (propertize "epic " 'face 'shadow)
            (agent-workspace--reader-link (agent-workspace--short-id (plist-get epic :id) prefix)
                                          'issue (plist-get epic :id))
            "  " (or (plist-get epic :title) "") "  "
            (agent-workspace--reader-bar (plist-get epic :done) (plist-get epic :total)))))

;; ====== ITS SECTIONS ======

(defun agent-workspace--reader-markdown (text width)
  "TEXT, Markdown, drawn WIDTH columns wide (Agent UI's markdown type).
Its headings, lists, task lists and code blocks in their language; TEXT
itself, wrapped, if it can't be."
  (let ((drawn (condition-case nil
                   (agent-ui-render (list :type "markdown" :id "issue" :markdown text)
                                    (agent-ui-context :width width :graphic (agent-workspace--graphic-p)))
                 (error nil))))
    (if (and drawn (not (string-prefix-p "⚠" drawn)))
        drawn
      (agent-ui-wrap text width))))

(defun agent-workspace--reader-tasks (text)
  "TEXT's list items as tasks, and how many are done: (TEXT DONE . TOTAL).
A list item without a box gets one (\"- it lexes\": \"- [ ] it lexes\");
one ticked, \"- [x]\", counts as done."
  (let ((done 0) (total 0))
    (cons (mapconcat (lambda (line)
                       (cond ((string-match "\\`\\([ \t]*[-*+][ \t]+\\)\\[\\([ xX]\\)\\]" line)
                              (cl-incf total)
                              (unless (equal (match-string 2 line) " ") (cl-incf done))
                              line)
                             ((string-match "\\`\\([ \t]*[-*+][ \t]+\\)" line)
                              (cl-incf total)
                              (concat (match-string 1 line) "[ ] " (substring line (match-end 0))))
                             (t line)))
                     (split-string text "\n") "\n")
          (cons done total))))

(defun agent-workspace--reader-indent (text &optional columns)
  "TEXT's lines each COLUMNS (3) columns in."
  (let ((pad (make-string (or columns 3) ?\s)))
    (mapconcat (lambda (line) (if (string-empty-p line) "" (concat pad line))) (split-string text "\n") "\n")))

(defun agent-workspace--reader-section (key title summary body folded)
  "Section KEY, TITLE its heading, BODY its text (lines, already in), a string.
FOLDED: its heading alone, ▸ before it, SUMMARY after it; else ▾,
BODY under it.  Each line carries KEY (`agent-workspace-reader-section')."
  (propertize
   (concat " " (propertize (if folded "▸ " "▾ ") 'face 'shadow) (propertize title 'face 'bold)
           (if (and folded summary (not (string-empty-p summary))) (concat "  " summary) "")
           "\n"
           (if folded "" (concat body "\n\n")))
   'agent-workspace-reader-section key))

(defun agent-workspace--reader-field (issue key)
  "ISSUE's field KEY (bd show's), a string, or nil when it has none."
  (when-let* ((value (alist-get key issue))
              ((stringp value))
              ((not (string-blank-p value))))
    (string-trim value "[\n]+" "[ \t\n]+")))

(defun agent-workspace--reader-first-line (text width)
  "TEXT's first line not blank, cut to WIDTH columns, dimmed."
  (propertize (agent-workspace--fit (or (seq-find (lambda (line) (not (string-blank-p line)))
                                                  (split-string text "\n"))
                                        "")
                                    width)
              'face 'shadow))

(defconst agent-workspace--reader-note-regexp
  "^\\([[:alnum:]][^,:\n]\\{0,30\\}?\\),? \\([0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}\\)\\(?: [0-9:]\\{4,8\\}\\)?:"
  "A note's start: \"NAME, DATE:\" (\"ada, 2026-12-14:\", \"linus 2026-12-15 03:13:\").")

(defun agent-workspace--reader-notes-split (text)
  "TEXT, notes, split at each paragraph starting \"NAME, DATE:\".
\((NAME DATE PART)...), in order; NAME and DATE nil for a part before
the first such paragraph.  \"Started.\nada, 2026-12-14: on it\":
\((nil nil \"Started.\") (\"ada\" \"2026-12-14\" \"ada, 2026-12-14: on it\"))."
  (let ((cuts (list 0))
        (start 0)
        (parts nil))
    (while (string-match agent-workspace--reader-note-regexp text start)
      (push (match-beginning 0) cuts)
      (setq start (match-end 0)))
    (setq cuts (delete-dups (nreverse (cons (length text) cuts))))
    (while (cdr cuts)
      (let ((part (string-trim (substring text (car cuts) (cadr cuts)))))
        (unless (string-empty-p part)
          (push (if (and (string-match agent-workspace--reader-note-regexp part)
                         (= (match-beginning 0) 0))
                    (list (match-string 1 part) (match-string 2 part) part)
                  (list nil nil part))
                parts)))
      (setq cuts (cdr cuts)))
    (nreverse parts)))

(defun agent-workspace--reader-notes-diff (before after)
  "What AFTER, notes, adds to BEFORE, notes too.
Its end past BEFORE; `rewritten' when it doesn't start with BEFORE; nil
if nothing."
  (let ((before (string-trim (or before "")))
        (after (string-trim (or after ""))))
    (cond ((string-empty-p after) nil)
          ((string-prefix-p before after)
           (let ((added (string-trim (substring after (length before)))))
             (unless (string-empty-p added) added)))
          (t 'rewritten))))

(defun agent-workspace--reader-updated (id new before)
  "What an update of issue ID did, NEW its fields' new values (an alist):
\(WORDS . NOTES), WORDS what it did (\"gave it to ada\"), nil if only
its notes changed; NOTES what it added to them (BEFORE: its notes
before), `rewritten', or nil."
  (let* ((status (alist-get 'status new))
         (assignee (assq 'assignee new))
         (words
          (delq nil
                (list
                 (cond ((and (equal status "open") assignee (member (cdr assignee) '(nil "")))
                        "gave it back")
                       (status (pcase status
                                 ("in_progress" "set it in progress") ("open" "opened it")
                                 ("closed" "closed it") (_ (format "set it %s" (string-replace "_" " " status)))))
                       ((and assignee (member (cdr assignee) '(nil ""))) "took it off its holder")
                       (assignee (format "gave it to %s" (cdr assignee))))
                 (and (assq 'title new) "renamed it")
                 (and (assq 'priority new) (numberp (alist-get 'priority new))
                      (format "made it P%d" (alist-get 'priority new)))
                 (and (assq 'issue_type new) (format "made it a %s" (alist-get 'issue_type new)))
                 (and (assq 'description new) "changed its description")
                 (and (assq 'design new) "changed its design")
                 (and (assq 'acceptance_criteria new) "changed its acceptance criteria")))))
    (ignore id)
    (cons (and words (string-join words ", "))
          (and (assq 'notes new) (agent-workspace--reader-notes-diff before (alist-get 'notes new))))))

(defun agent-workspace--reader-json (value)
  "VALUE, an event's old or new value, as an alist if it's a JSON object."
  (and (stringp value) (string-prefix-p "{" value)
       (condition-case nil
           (json-parse-string value :object-type 'alist :array-type 'list :null-object nil :false-object nil)
         (error nil))))

(defun agent-workspace--reader-story (issue events)
  "ISSUE's story, from bd's EVENTS and its comments, oldest first.
Items, plists: :time (a `float-time'), :who (an actor's name), :what
\(what they did, a line: \"filed it, labelled build\", \"claimed it\",
\"note: Started on it.\"), :text (a comment's whole, Markdown).  Labels
given at once, one item; its notes split at each \"NAME, DATE:\" (each
part by the update that added it: its time; its NAME), those no event
added placed by their DATE; its comments."
  (let ((items nil)
        (notes nil)
        (notes-changed nil)
        (id (alist-get 'id issue)))
    (cl-flet ((add (time who what &optional text)
                (push (list :time time :who who :what what :text text) items))
              (notes-of (time who added)
                (dolist (part (agent-workspace--reader-notes-split added))
                  (push (list :time time :who (or (nth 0 part) who)
                              :what (concat "note: " (car (split-string (nth 2 part) "\n"))))
                        items))))
      (dolist (event (and (consp events) (agent-workspace--reader-by-time events)))
        (let ((time (or (agent-workspace--reader-time (alist-get 'created_at event)) 0))
              (who (or (alist-get 'actor event) "?"))
              (type (alist-get 'event_type event))
              (comment (alist-get 'comment event))
              (last (car items)))
          (pcase type
            ("created" (add time who "filed it"))
            ((or "label_added" "label_removed")
             (let* ((added (equal type "label_added"))
                    (label (if (and (stringp comment) (string-match ": \\(.+\\)\\'" comment))
                               (match-string 1 comment)
                             "?"))
                    (kind (if added :labelled :unlabelled)))
               ;; Given at once (as it's filed, handed on): one item.
               (if (and last (equal (plist-get last :who) who)
                        (<= (abs (- time (plist-get last :time))) 5)
                        (or (plist-get last kind) (and added (equal (plist-get last :what) "filed it"))))
                   (setcar items (plist-put last kind (append (plist-get last kind) (list label))))
                 (push (list :time time :who who kind (list label)) items))))
            ("claimed" (add time who "claimed it"))
            ("closed" (add time who "closed it"))
            ("reopened" (add time who "opened it again"))
            ("dependency_added"
             (add time who (concat "linked "
                                   (string-remove-prefix "Added dependency: "
                                                         (or (alist-get 'new_value event) comment "")))))
            ("updated"
             (let* ((new (agent-workspace--reader-json (alist-get 'new_value event)))
                    (did (agent-workspace--reader-updated id new notes)))
               (when (car did) (add time who (car did)))
               (pcase (cdr did)
                 ('nil)
                 ('rewritten (add time who "rewrote its notes"))
                 (added (notes-of time who added)))
               (when (assq 'notes new)
                 (setq notes (alist-get 'notes new)
                       notes-changed t))))
            (_ (when (stringp type) (add time who (string-replace "_" " " type)))))))
      ;; Its notes when no event changed them (set as it was filed, an older
      ;; bd): by their date, else as it was filed.
      (when-let* ((text (and (not notes-changed) (agent-workspace--reader-field issue 'notes))))
        (dolist (part (agent-workspace--reader-notes-split text))
          (push (list :time (or (and (nth 1 part) (agent-workspace--reader-time (concat (nth 1 part) "T12:00:00Z")))
                                (agent-workspace--reader-time (alist-get 'created_at issue))
                                0)
                      :who (or (nth 0 part) (alist-get 'created_by issue) "?")
                      :what (concat "note: " (car (split-string (nth 2 part) "\n"))))
                items)))
      (dolist (comment (alist-get 'comments issue))
        (push (list :time (or (agent-workspace--reader-time (alist-get 'created_at comment)) 0)
                    :who (or (alist-get 'author comment) "?")
                    :what "comment:" :text (or (alist-get 'text comment) ""))
              items)))
    (mapcar (lambda (item)
              (let ((labelled (plist-get item :labelled))
                    (unlabelled (plist-get item :unlabelled)))
                (if (or labelled unlabelled)
                    (plist-put item :what
                               (string-join
                                (delq nil (list (and (equal (plist-get item :what) "filed it") "filed it")
                                                (and labelled (concat "labelled " (string-join labelled ", ")))
                                                (and unlabelled (concat "took " (string-join unlabelled ", ")
                                                                        " off"))))
                                ", "))
                  item)))
            (seq-sort-by (lambda (item) (plist-get item :time)) #'< (nreverse items)))))

(defun agent-workspace--reader-who (project name you)
  "NAME, an actor, as the story shows it.
An agent of PROJECT's crew in its colour; YOU (your name, as bd writes
it) as \"you\"."
  (cond ((and you (equal name you)) (propertize "you" 'face 'bold))
        ((when-let* ((agent (agent-workspace-agent name project)))
           (agent-workspace-agent-name-text agent)))
        (t (propertize name 'face 'bold))))

(defun agent-workspace--reader-story-text (project issue events width)
  "ISSUE's story drawn WIDTH columns wide, 3 in (from EVENTS), in PROJECT.
A closed issue's close reason first; then a line an item: its time (a
day's heading before when it spans days), who, what; a comment's text
under it, as Markdown."
  (let* ((items (agent-workspace--reader-story issue events))
         (you (let ((default-directory project)) (agent-workspace--git-line "config" "user.name")))
         (whos (mapcar (lambda (item) (agent-workspace--reader-who project (plist-get item :who) you)) items))
         (who-width (min 12 (apply #'max 3 (mapcar #'string-width whos))))
         (days (delete-dups (mapcar (lambda (item) (format-time-string "%F" (plist-get item :time))) items)))
         (indent (+ 5 2 who-width 2))
         (day nil)
         (lines nil))
    (when-let* (((equal (alist-get 'status issue) "closed"))
                (reason (agent-workspace--reader-field issue 'close_reason)))
      (push (concat "   " (propertize "✓ Closed:" 'face 'success)) lines)
      (push (agent-workspace--reader-indent (agent-workspace--reader-markdown reason (- width 5)) 5) lines)
      (push "" lines))
    (cl-loop for item in items
             for who in whos
             do (let ((date (format-time-string "%F" (plist-get item :time))))
                  (when (and (cdr days) (not (equal date day)))
                    (push (concat "   " (propertize (format-time-string "%a %e %b" (plist-get item :time))
                                                    'face '(shadow bold)))
                          lines))
                  (setq day date))
             (let* ((what (plist-get item :what))
                    (text (plist-get item :text))
                    (short (and text (not (string-search "\n" (string-trim text)))
                                (<= (+ indent (string-width what) 1 (string-width (string-trim text))) width)))
                    (head (concat "   " (propertize (format-time-string "%H:%M" (plist-get item :time)) 'face 'shadow)
                                  "  " (agent-workspace--fit who who-width)
                                  (make-string (max 0 (- who-width (string-width who))) ?\s) "  ")))
               (push (concat head
                             (agent-workspace--fit (if short (concat what " " (string-trim text)) what)
                                                   (max 10 (- width indent))))
                     lines)
               (when (and text (not short))
                 (push (agent-workspace--reader-indent
                        (agent-workspace--reader-markdown (string-trim text) (max 20 (- width indent)))
                        indent)
                       lines))))
    (and lines (string-join (nreverse lines) "\n"))))

(defun agent-workspace--reader-issue-row (dep prefix width &optional kind)
  "An issue linked, DEP (bd's alist: id, title, status, type), a line.
WIDTH wide: KIND (\"blocks\", a column), its status's glyph, its type, its id
\(a link, without PREFIX), its title."
  (let* ((id (alist-get 'id dep))
         (status (alist-get 'status dep))
         (head (concat "   " (if kind (concat (propertize (format "%-11s" kind) 'face 'shadow) " ") "")
                       (agent-workspace--reader-status-glyph status) " "
                       (agent-workspace-type-glyph (alist-get 'issue_type dep) (equal status "closed")) " "
                       (agent-workspace--reader-link (agent-workspace--short-id id prefix) 'issue id) "  ")))
    (concat head (propertize (agent-workspace--fit (or (alist-get 'title dep) "") (max 8 (- width (string-width head))))
                             'face (and (equal status "closed") 'shadow)))))

(defun agent-workspace--reader-links-of (issue dependents)
  "ISSUE's links but its children: ((KIND . DEP)...), DEP bd's alist.
Its parent, what blocks it, what it blocks (DEPENDENTS, bd dep list's),
the issues it's related to, and the rest by their type."
  (append
   (seq-keep (lambda (dep)
               (let ((type (alist-get 'dependency_type dep)))
                 (cons (pcase type
                         ("parent-child" "parent") ("blocks" "blocked by")
                         ((or "related" "relates-to") "see") ("discovered-from" "found from")
                         (_ (string-replace "-" " " (or type "linked"))))
                       dep)))
             (alist-get 'dependencies issue))
   (seq-keep (lambda (dep)
               (let ((type (alist-get 'dependency_type dep)))
                 (unless (equal type "parent-child")
                   (cons (pcase type
                           ("blocks" "blocks") ((or "related" "relates-to") "see") ("discovered-from" "led to")
                           (_ (concat (string-replace "-" " " (or type "linked")) " by")))
                         dep))))
             (and (consp dependents) dependents))))

(defun agent-workspace--reader-children (dependents)
  "The children among DEPENDENTS (bd dep list's), those open first.
Those in progress, then the other open ones, then those closed, the last
closed first."
  (let ((children (seq-filter (lambda (dep) (equal (alist-get 'dependency_type dep) "parent-child"))
                              (and (consp dependents) dependents))))
    (append (seq-filter (lambda (dep) (equal (alist-get 'status dep) "in_progress")) children)
            (seq-remove (lambda (dep) (member (alist-get 'status dep) '("in_progress" "closed"))) children)
            (seq-sort-by (lambda (dep) (or (alist-get 'closed_at dep) "")) #'string>
                         (seq-filter (lambda (dep) (equal (alist-get 'status dep) "closed")) children)))))

(defun agent-workspace--reader-text (project id data width window)
  "Issue ID of PROJECT as the reader draws it from DATA, WIDTH wide: a string.
Its title in full; its badges; its labels, who holds it, the roles it went
through (in a flow, its Flow section says it; in none of its project's, why
under them), its epic; then its sections (see
`agent-workspace--reader-section'), those folded as
`agent-workspace--reader-folded' says.  WINDOW: the one it's shown in, or
nil."
  (let ((issue (plist-get data :issue))
        (prefix (agent-workspace--reader-prefix project))
        (folded agent-workspace--reader-folded)
        (inner (- width 3)))
    (pcase issue
      ('nil (propertize (format "\n   Fetching %s…\n" id) 'face 'shadow))
      ('error (propertize (format "\n   bd didn't answer: bd show %s, in the project, says why.\n" id) 'face 'shadow))
      (_
       (let* ((events (plist-get data :events))
              (dependents (plist-get data :dependents))
              (branch (plist-get data :branch))
              (children (agent-workspace--reader-children dependents))
              (links (agent-workspace--reader-links-of issue dependents))
              (flow (agent-workspace--reader-flow-section project data width window (memq 'flow folded)))
              (head (delq nil
                          (list (agent-workspace--reader-title issue width)
                                (agent-workspace--reader-badges project issue)
                                (agent-workspace--reader-labels project issue)
                                (when-let* ((holder (agent-workspace--reader-holder project issue)))
                                  (propertize holder 'agent-workspace-reader-holder t))
                                (unless flow (agent-workspace--reader-trail project issue events))
                                (when-let* (((not flow))
                                            (why (agent-workspace--flow-missing project (agent-workspace--issue issue))))
                                  (propertize (concat "in no flow: " why) 'face 'warning))
                                (agent-workspace--reader-epic-line project data prefix))))
              (sections nil))
         (cl-flet ((section (key title summary body)
                     (push (agent-workspace--reader-section key title summary body (memq key folded)) sections))
                   (markdown (text) (agent-workspace--reader-indent (agent-workspace--reader-markdown text inner))))
           (when flow
             (apply #'section 'flow flow))
           (when-let* ((chain (agent-workspace--chain-section project data id prefix width (memq 'chain folded))))
             (apply #'section 'chain chain))
           (when-let* ((text (agent-workspace--reader-field issue 'description)))
             (section 'description "Description" (agent-workspace--reader-first-line text inner) (markdown text)))
           (when-let* ((text (agent-workspace--reader-field issue 'design)))
             (section 'design "Design" (agent-workspace--reader-first-line text inner) (markdown text)))
           (when-let* ((text (agent-workspace--reader-field issue 'acceptance_criteria)))
             (pcase-let ((`(,tasks ,done . ,total) (agent-workspace--reader-tasks text)))
               (section 'acceptance (if (> total 0) (format "Acceptance · %d of %d" done total) "Acceptance")
                        "" (markdown tasks))))
           (when-let* ((text (agent-workspace--reader-field issue 'notes)))
             (section 'notes "Notes" (agent-workspace--reader-first-line text inner) (markdown text)))
           (when children
             (let ((done (seq-count (lambda (dep) (equal (alist-get 'status dep) "closed")) children))
                   (closed 0))
               (section 'children (format "Children · %d of %d done" done (length children)) ""
                        (string-join
                         (delq nil
                               (append
                                (mapcar (lambda (dep)
                                          (when (or (not (equal (alist-get 'status dep) "closed"))
                                                    (<= (cl-incf closed) 10))
                                            (agent-workspace--reader-issue-row dep prefix width)))
                                        children)
                                (and (> done 10)
                                     (list (propertize (format "   … and %d more closed" (- done 10)) 'face 'shadow)))))
                         "\n"))))
           (let ((story (agent-workspace--reader-story-text project issue events width)))
             (section 'story (if (eq events 'error) "Story (bd's history didn't answer)" "Story")
                      (propertize (format "%d" (length (agent-workspace--reader-story issue events))) 'face 'shadow)
                      (or story (propertize "   nothing yet" 'face 'shadow))))
           (when branch
             (let ((summary (concat (plist-get branch :branch)
                                    (propertize " · " 'face 'shadow)
                                    (pcase (plist-get branch :ahead)
                                      ('nil "")
                                      (0 (format "nothing %s hasn't" (plist-get branch :main)))
                                      (1 "1 commit")
                                      (n (format "%d commits" n)))
                                    (pcase (plist-get branch :merges)
                                      ('cleanly (concat (propertize " · " 'face 'shadow)
                                                        (propertize "merges cleanly" 'face 'success)))
                                      ('conflicts (concat (propertize " · " 'face 'shadow)
                                                          (propertize "conflicts" 'face 'warning)))
                                      (_ "")))))
               (section 'branch "Branch" summary
                        (string-join
                         (append (list (concat "   " summary
                                               (if (and (plist-get branch :behind) (> (plist-get branch :behind) 0))
                                                   (propertize (format " · %d behind %s" (plist-get branch :behind)
                                                                       (plist-get branch :main))
                                                               'face 'shadow)
                                                 "")))
                                 (mapcar (lambda (line) (concat "   " (agent-workspace--fit line inner)))
                                         (plist-get branch :commits))
                                 (list (propertize "   d: its changes" 'face 'shadow)))
                         "\n"))))
           (when links
             (section 'links "Links"
                      (mapconcat (pcase-lambda (`(,kind . ,dep))
                                   (concat kind " "
                                           (agent-workspace--reader-link
                                            (agent-workspace--short-id (alist-get 'id dep) prefix) 'issue (alist-get 'id dep))
                                           (propertize (format " (%s)" (nth 2 (agent-workspace--reader-status
                                                                               (alist-get 'status dep))))
                                                       'face 'shadow)))
                                 links (propertize " · " 'face 'shadow))
                      (mapconcat (pcase-lambda (`(,kind . ,dep)) (agent-workspace--reader-issue-row dep prefix width kind))
                                 links "\n"))))
         (concat (mapconcat (lambda (line) (concat " " line)) head "\n") "\n"
                 " " (propertize (make-string (- width 1) ?─) 'face 'shadow) "\n"
                 (apply #'concat (nreverse sections))))))))

;; ====== DRAWING ======

(defun agent-workspace--reader-width-of (window)
  "The reader's width in WINDOW: `agent-workspace--reader-width' at most."
  (if window
      (max 30 (min agent-workspace--reader-width
                   (- (window-body-width window) (if (agent-workspace--graphic-p) 1 2))))
    agent-workspace--reader-width))

(defconst agent-workspace--reader-link-regexps
  `((url . "\\bhttps?://[^][ \t\n<>()\"'`]+[^][ \t\n<>()\"'`.,;:!?]")
    (file . "\\(?:^\\|[^[:alnum:]_./~-]\\)\\(\\(?:~/\\|/\\)?\\(?:[[:alnum:]_.-]+/\\)*[[:alnum:]_-][[:alnum:]_.-]*\\.[[:alpha:]][[:alnum:]]*\\):\\([0-9]+\\)\\b")
    (commit . "\\(?:^\\|[^[:alnum:]_./-]\\)\\([0-9a-f]\\{7,40\\}\\)\\(?:$\\|[^[:alnum:]_/-]\\)"))
  "What becomes a link in the reader's text: ((KIND . REGEXP)...).
A file's and a commit's in their first group (a file's line in its
second); a commit has a letter and a digit.")

(defun agent-workspace--reader-linkify (prefix)
  "The current buffer's URLs, issue ids, path:line and commits made links.
Its issue ids those starting with PREFIX; but where there's a link
already."
  (let ((id-regexp (and prefix (not (string-empty-p prefix))
                        (concat "\\(?:^\\|[^[:alnum:]_./-]\\)\\(" (regexp-quote prefix)
                                "[[:alnum:]]+\\(?:\\.[0-9]+\\)*\\)\\(?:$\\|[^[:alnum:]_/-]\\)"))))
    (pcase-dolist (`(,kind . ,regexp)
                   (append (list (car agent-workspace--reader-link-regexps))
                           (and id-regexp (list (cons 'issue id-regexp)))
                           (cdr agent-workspace--reader-link-regexps)))
      (goto-char (point-min))
      (while (re-search-forward regexp nil t)
        (let* ((group (if (eq kind 'url) 0 1))
               (start (match-beginning group))
               (end (match-end group))
               (text (match-string-no-properties group))
               (target (pcase kind
                         ('file (cons text (string-to-number (match-string 2))))
                         (_ text))))
          (when (eq kind 'file) (setq end (match-end 2)))
          ;; Back to just past it: a match's last character may start the next.
          (goto-char end)
          (when (and (not (text-property-not-all start end 'agent-workspace-reader-link nil) )
                     (or (not (eq kind 'commit))
                         (and (string-match-p "[a-f]" text) (string-match-p "[0-9]" text))))
            (add-face-text-property start end 'link)
            (add-text-properties start end
                                 (list 'agent-workspace-reader-link (cons kind target)
                                       'mouse-face 'highlight
                                       'keymap agent-workspace-reader-link-map
                                       'help-echo "RET: follow it"))))))))

(defun agent-workspace--reader-spot (pos)
  "Where POS is in the reader: (SECTION LINE COLUMN).
SECTION nil above the first; LINE from its heading, both from 0."
  (save-excursion
    (goto-char pos)
    (let* ((column (- (point) (line-beginning-position)))
           (section (get-text-property (min (point) (max (point-min) (1- (point-max))))
                                       'agent-workspace-reader-section))
           (first (and section (text-property-any (point-min) (point-max) 'agent-workspace-reader-section section))))
      (list section (count-lines (or first (point-min)) (line-beginning-position)) column))))

(defun agent-workspace--reader-spot-position (spot)
  "The position of SPOT (`agent-workspace--reader-spot') as it's drawn now.
Past its section's end: its last line.  Its section gone: the start."
  (pcase-let* ((`(,section ,line ,column) spot)
               (first (if section
                          (text-property-any (point-min) (point-max) 'agent-workspace-reader-section section)
                        (point-min)))
               (end (and first (next-single-property-change first 'agent-workspace-reader-section nil (point-max)))))
    (if (not first)
        (point-min)
      (save-excursion
        (goto-char first)
        (forward-line line)
        (when (and (>= (point) end) (< end (point-max)))
          (goto-char (1- end)))
        (min (+ (line-beginning-position) column) (line-end-position))))))

(defun agent-workspace--reader-draw (buffer)
  "BUFFER's issue drawn (the reader's), from what's fetched of it.
The cursor and the window's start kept on the line of the section they
were on for the same issue drawn again, whatever grew above it (its flow,
a step more); another, at its start.  The region kept so too, or dropped,
its mark's section gone or another issue drawn."
  (with-current-buffer buffer
    (agent-workspace--in-drawing-frame
      (let* ((window (get-buffer-window buffer t))
             (same (equal agent-workspace--reader-drawn agent-workspace--reader-id))
             (point (and same (agent-workspace--reader-spot (if window (window-point window) (point)))))
             (start (and same window (agent-workspace--reader-spot (window-start window))))
             (mark (and same (mark t) (agent-workspace--reader-spot (mark t))))
             ;; Drawn from a timer: the region not deactivated after.
             (deactivate-mark nil)
             (inhibit-read-only t))
        (erase-buffer)
        (when agent-workspace--reader-id
          (insert (agent-workspace--reader-text agent-workspace--reader-project agent-workspace--reader-id
                                                agent-workspace--reader-data
                                                (agent-workspace--reader-width-of window) window))
          (agent-workspace--reader-linkify (agent-workspace--reader-prefix agent-workspace--reader-project
                                                                           agent-workspace--reader-id)))
        (setq agent-workspace--reader-drawn agent-workspace--reader-id)
        (agent-workspace--put-mark
         (and mark
              (or (not (car mark))
                  (text-property-any (point-min) (point-max) 'agent-workspace-reader-section (car mark)))
              (agent-workspace--reader-spot-position mark)))
        (goto-char (if same (agent-workspace--reader-spot-position point) (point-min)))
        (when window
          (set-window-start window (if same (agent-workspace--reader-spot-position start) (point-min)) t)
          (set-window-point window (point)))
        (agent-workspace--reader-sought window))))
  (agent-workspace--chain-read-due buffer))

(defun agent-workspace--reader-sought (window)
  "The cursor on the section the reader seeks, at WINDOW's top, once drawn.
Nothing if it seeks none (`agent-workspace--reader-seek'), or while it
isn't drawn; another issue read meanwhile, given up."
  (pcase-let ((`(,id . ,section) agent-workspace--reader-seek))
    (cond ((not id))
          ((not (equal id agent-workspace--reader-id)) (setq agent-workspace--reader-seek nil))
          (t (when-let* ((at (text-property-any (point-min) (point-max) 'agent-workspace-reader-section section)))
               (setq agent-workspace--reader-seek nil)
               (goto-char at)
               (when window
                 (set-window-start window at)
                 (set-window-point window at)))))))

(defun agent-workspace--reader-show-section (project id section)
  "Issue ID of PROJECT's read at its SECTION, opened, the cursor there.
SECTION: `flow', or `chain'.
As `agent-workspace--reader-show' reads it; without that section, at its
start."
  (with-current-buffer (agent-workspace--reader-buffer project)
    (setq agent-workspace--reader-seek (cons id section)
          agent-workspace--reader-folded (remq section agent-workspace--reader-folded)))
  (agent-workspace--reader-show project id t))

(defun agent-workspace--reader-holder-update (project &optional agent)
  "PROJECT's reader's holder line drawn again, if it changed.
Its agent's state, where it is, its time (AGENT's change: only if it's
its holder).
Nothing else of it drawn."
  (when-let* ((buffer (agent-workspace--reader-shown project)))
    (with-current-buffer buffer
      (when-let* ((issue (agent-workspace--reader-issue))
                  ((or (not agent)
                       (equal (alist-get 'assignee issue) (agent-workspace-agent-name agent))
                       (equal (agent-workspace-agent-issue agent) agent-workspace--reader-id)))
                  (match (save-excursion
                           (goto-char (point-min))
                           (text-property-search-forward 'agent-workspace-reader-holder t t))))
        (agent-workspace--in-drawing-frame
          (let ((line (or (agent-workspace--reader-holder project issue) ""))
                (start (prop-match-beginning match))
                (end (prop-match-end match)))
            (unless (equal (substring-no-properties line) (buffer-substring-no-properties start end))
              (let ((inhibit-read-only t)
                    (window (get-buffer-window buffer t)))
                (save-excursion
                  (goto-char start)
                  (delete-region start end)
                  (insert (propertize line 'agent-workspace-reader-holder t)))
                (when window (set-window-point window (point)))))))))))

(defun agent-workspace--reader-changed-h (agent what)
  "AGENT's WHAT changed: its crew's reader's holder line drawn again.
If it's AGENT's.  A part of its flow's step started or over (`part'): the
flow of the issue read worked out again.  In
`agent-workspace-change-functions'."
  (when-let* (((eq what 'part))
              (project (agent-workspace-agent-project agent))
              (buffer (agent-workspace--reader-find project))
              ((plist-get (buffer-local-value 'agent-workspace--reader-data buffer) :flow)))
    (agent-workspace--reader-flow-again buffer project (buffer-local-value 'agent-workspace--reader-id buffer)))
  (when (memq what '(state issue renamed colour activity forgotten))
    (agent-workspace--reader-holder-update (agent-workspace-agent-project agent) agent)))

;; ====== ITS PLACE IN THE APP ======

(defun agent-workspace--reader-place (app area)
  "APP's issue reader in window AREA, the stage's place, drawn.
The issue list and the minimap stay."
  (let ((buffer (agent-workspace--reader-buffer (agent-workspace--app-project app))))
    (set-window-dedicated-p area nil)
    (set-window-buffer area buffer)
    (set-window-parameter area 'header-line-format nil)
    (dolist (parameter '(mode-line-format tab-line-format))
      (set-window-parameter area parameter 'none))
    (set-window-display-table area nil)
    (agent-workspace--reader-draw buffer)))

(defun agent-workspace--reader-below-window (project)
  "The window showing PROJECT's issue reader below its list, or nil."
  (when-let* ((app (agent-workspace--app project))
              ((agent-workspace--shown-p app))
              (buffer (agent-workspace--reader-find project))
              (window (get-buffer-window buffer (agent-workspace--app-frame app)))
              ((eq (window-parameter window 'window-side) 'left)))
    window))

(defun agent-workspace--reader-rows (project)
  "The rows PROJECT's issue reader below its list takes, or nil: no room.

The rows PROJECT's issue reader below its list takes, as its app's left
column is now (the list, the reader below it if it's there, the minimap
under them): `agent-workspace-issue-view-share' of the column, fewer if
the list would keep fewer than `agent-workspace--reader-least-rows'.
nil under 4 (a frame too low), or with its list not shown.  A column
of 38 rows, the minimap's 4 of them: 15."
  (when-let* ((app (agent-workspace--app project))
              ((agent-workspace--shown-p app))
              (list (get-buffer-window (agent-workspace--issues-buffer project) (agent-workspace--app-frame app))))
    (let* ((minimap (and (fboundp 'agent-workspace--minimap-window) (agent-workspace--minimap-window project)))
           (below (agent-workspace--reader-below-window project))
           (above (+ (window-total-height list) (if below (window-total-height below) 0)))
           (rows (min (round (* agent-workspace-issue-view-share
                                (+ above (if minimap (window-total-height minimap) 0))))
                      (- above agent-workspace--reader-least-rows))))
      (and (>= rows 4) rows))))

(defun agent-workspace--reader-below-place (app)
  "APP's issue reader below its list, if it's open there and there's room.

APP's issue reader below its list, if it's open there (RET, o) and
there's room for it (`agent-workspace--reader-rows'): between the list
and the minimap, drawn.  Called as APP is laid out, after the minimap's
place."
  (when-let* ((project (agent-workspace--app-project app))
              (buffer (agent-workspace--reader-find project))
              ((buffer-local-value 'agent-workspace--reader-below buffer))
              ((not (eq (agent-workspace--app-view app) 'reader)))
              (rows (agent-workspace--reader-rows project))
              (window (display-buffer-in-side-window
                       buffer '((side . left) (slot . 1) (dedicated . t)
                                (window-parameters . ((no-delete-other-windows . t)
                                                      (mode-line-format . none) (tab-line-format . none)))))))
    ;; Split off the minimap's window (slot 2, after it), the whole column
    ;; giving its rows: the minimap as tall as its lines again, then this
    ;; one ROWS tall, the list giving or taking the rest.
    (when-let* ((minimap (and (fboundp 'agent-workspace--minimap-window)
                              (agent-workspace--minimap-window project))))
      (agent-workspace--minimap-size minimap project))
    (window-preserve-size window nil nil)
    (let ((delta (window-resizable window (- rows (window-total-height window)))))
      (unless (zerop delta)
        (window-resize window delta)))
    (window-preserve-size window nil t)
    (agent-workspace--reader-draw buffer)
    window))

(defun agent-workspace--reader-view-back (came)
  "The app's view q gives back, from where the reader CAME from.
\(VIEW . BUFFER), see `agent-workspace--reader-came-from': the Activity
panel full size or the branches, if RET came from there; else the
stage."
  (if (memq (car came) '(activity branches)) (car came) 'stage))

(defun agent-workspace--reader-wants-below (buffer)
  "Non-nil if BUFFER, an issue reader, reads its issues below the list.
Where o moved it; else where `agent-workspace-issue-view-place' says, a
reader made before the package was loaded again too.  Only `stage' is
the stage's place: anything else, below the list."
  (not (eq (or (buffer-local-value 'agent-workspace--reader-where buffer) agent-workspace-issue-view-place)
           'stage)))

(defun agent-workspace--reader-open (app buffer from)
  "APP's issue reader, BUFFER, opened where it's read, APP laid out again.

APP's issue reader, BUFFER, opened where it's read
\(`agent-workspace--reader-wants-below'): below the list, or in the
stage's place, APP laid out again.  Where it came from noted for q:
APP's view, FROM the buffer the cursor was in.  Below the list without
room for it (a frame too low): in the stage's place, saying so."
  (let* ((wants-below (agent-workspace--reader-wants-below buffer))
         (below (and wants-below (agent-workspace--reader-rows (agent-workspace--app-project app)))))
    (with-current-buffer buffer
      (setq agent-workspace--reader-came-from (cons (agent-workspace--app-view app) from)
            agent-workspace--reader-back nil
            agent-workspace--reader-forward nil
            agent-workspace--reader-below (and below t)))
    (unless below
      (when wants-below
        (message "No room below the issue list (the frame is too low): the issue in the stage's place"))
      (setf (agent-workspace--app-view app) 'reader))
    (with-selected-frame (agent-workspace--app-frame app)
      (agent-workspace-layout app))))

(defun agent-workspace--reader-show (project id &optional select)
  "Issue ID of PROJECT's read below its issue list, or in the stage's place.

Issue ID of PROJECT's read below its app's issue list, or in its stage's
place, where the reader's open; closed, where it's read
\(`agent-workspace-issue-view-place', then where o moved it), the app
laid out again.  Drawn at once from what was last fetched of it, then
fetched (bd, in the background).  SELECT: the cursor in it; `soon', its
fetch in a moment (the list's cursor moving)."
  (let ((app (agent-workspace--app project))
        (buffer (agent-workspace--reader-buffer project))
        (from (window-buffer (selected-window))))
    (with-current-buffer buffer
      (unless (equal id agent-workspace--reader-id)
        (agent-workspace--reader-stop)
        (setq agent-workspace--reader-id id
              agent-workspace--reader-data (gethash id agent-workspace--reader-cache))))
    (if (agent-workspace--reader-shown project)
        (agent-workspace--reader-draw buffer)
      (agent-workspace--reader-open app buffer from))
    (if (eq select 'soon)
        (agent-workspace--reader-fetch-soon buffer)
      (agent-workspace--reader-fetch-now buffer))
    (when-let* (((eq select t))
                (window (get-buffer-window buffer)))
      (select-window window))
    buffer))

(defun agent-workspace--reader-follow-list (project id)
  "PROJECT's issue list's cursor on issue ID: the reader shows it.
If it's shown (mail-style); fetched once the cursor rests."
  (when-let* ((buffer (agent-workspace--reader-shown project))
              (id)
              ((not (equal id (buffer-local-value 'agent-workspace--reader-id buffer)))))
    (with-current-buffer buffer
      (setq agent-workspace--reader-back nil
            agent-workspace--reader-forward nil))
    (agent-workspace--reader-show project id 'soon)))

(defun agent-workspace--reader-visit (id &optional back)
  "Issue ID shown here, the one shown before noted for l (BACK: for r)."
  (unless (equal id agent-workspace--reader-id)
    (if back
        (push agent-workspace--reader-id agent-workspace--reader-forward)
      (push agent-workspace--reader-id agent-workspace--reader-back))
    (agent-workspace--reader-show agent-workspace--reader-project id t)))

;; ====== ITS COMMANDS ======

(defun agent-workspace--reader-here ()
  "The reader's project and issue id: (PROJECT . ID), or a user error."
  (unless (and agent-workspace--reader-project agent-workspace--reader-id)
    (user-error "No issue here"))
  (cons agent-workspace--reader-project agent-workspace--reader-id))

(defun agent-workspace-reader-quit ()
  "The issue reader closed (q), the cursor where it was.
Below the list: the list gets its rows back.  In the stage's place: the
stage back, as it was (the Activity panel full size, or the branches, if
RET came from there)."
  (interactive)
  (let ((app (or (agent-workspace--app agent-workspace--reader-project) (user-error "The crew's app is closed")))
        (came agent-workspace--reader-came-from))
    (agent-workspace--reader-stop)
    (setq agent-workspace--reader-below nil)
    (when (eq (agent-workspace--app-view app) 'reader)
      (setf (agent-workspace--app-view app) (agent-workspace--reader-view-back came)))
    (agent-workspace--view-closed app (cdr came))))

(defun agent-workspace--reader-killed-h ()
  "The issue reader killed (C-x k, any `kill-buffer'): closed as q closes it.
Below the list, the list gets its rows back; in the stage's place, what
RET came from is back.  The cursor, if it was in it, where RET was.  Its
fetch stopped.  Nothing while its app closes.  In its `kill-buffer-hook'."
  (agent-workspace--reader-stop)
  (when-let* ((app (agent-workspace--app agent-workspace--reader-project))
              ((or agent-workspace--reader-below (eq (agent-workspace--app-view app) 'reader))))
    (when (eq (agent-workspace--app-view app) 'reader)
      (setf (agent-workspace--app-view app) (agent-workspace--reader-view-back agent-workspace--reader-came-from)))
    (agent-workspace--view-killed app (cdr agent-workspace--reader-came-from))))

(defun agent-workspace-reader-move ()
  "The issue moved to the other place (o): below the list, or the stage's.

The issue read below the list moved to the stage's place, or back: the
stage given back as q gives it, the list giving the issue its rows.
The issues opened after it are read there too, while the app is open
\(`agent-workspace-issue-view-place': where the first is).  The cursor
in it; what's fetched of it kept, and the links followed (l, r).  Below
the list without room for it (a frame too low): a user error."
  (interactive)
  (pcase-let* ((`(,project . ,_) (agent-workspace--reader-here))
               (app (or (agent-workspace--app project) (user-error "The crew's app is closed")))
               (buffer (current-buffer))
               (came agent-workspace--reader-came-from))
    (if (eq (agent-workspace--app-view app) 'reader)
        (progn
          (unless (agent-workspace--reader-rows project)
            (user-error "No room below the issue list: the frame is too low (%d rows)"
                        (window-total-height (frame-root-window (agent-workspace--app-frame app)))))
          (setq agent-workspace--reader-where 'below
                agent-workspace--reader-below t)
          (setf (agent-workspace--app-view app) (agent-workspace--reader-view-back came)))
      (setq agent-workspace--reader-where 'stage
            agent-workspace--reader-below nil
            ;; q there gives back the view it's moved from, the cursor to where RET was.
            agent-workspace--reader-came-from (cons (agent-workspace--app-view app) (cdr came)))
      (setf (agent-workspace--app-view app) 'reader))
    (with-selected-frame (agent-workspace--app-frame app)
      (agent-workspace-layout app))
    (when-let* ((window (get-buffer-window buffer)))
      (select-window window))))

(defun agent-workspace-reader-next (&optional n)
  "The next issue in the list's order (N: that many; back if negative).
The list's cursor goes there too."
  (interactive "p")
  (pcase-let* ((`(,project . ,id) (agent-workspace--reader-here))
               (list (agent-workspace--issues-buffer project))
               (window (get-buffer-window list t))
               (issue (with-current-buffer list
                        (let* ((start (if window (window-point window) (point)))
                               (was (or (agent-workspace--issues-goto-id id) (goto-char start))))
                          ;; A folded section's heading isn't an issue: past it.
                          (while (progn (agent-workspace-issue-next (or n 1))
                                        (and (not (get-text-property (point) 'agent-workspace-issue))
                                             (/= (point) was)))
                            (setq was (point)))
                          (let ((found (get-text-property (point) 'agent-workspace-issue)))
                            ;; None there: the cursor where it was.
                            (unless found (goto-char start))
                            (when window (set-window-point window (point)))
                            (agent-workspace--issues-highlight)
                            found)))))
    (if (or (not issue) (equal (plist-get issue :id) id))
        (message "No %s issue in the list" (if (< (or n 1) 0) "previous" "next"))
      (setq agent-workspace--reader-back nil
            agent-workspace--reader-forward nil)
      (agent-workspace--reader-show project (plist-get issue :id) t))))

(defun agent-workspace-reader-previous (&optional n)
  "The previous issue in the list's order (N: that many back)."
  (interactive "p")
  (agent-workspace-reader-next (- (or n 1))))

(defun agent-workspace-reader-back ()
  "The issue shown before the link followed to this one (l)."
  (interactive)
  (agent-workspace--reader-here)
  (unless agent-workspace--reader-back
    (user-error "No issue to go back to: l goes back through the links followed"))
  (agent-workspace--reader-visit (pop agent-workspace--reader-back) t))

(defun agent-workspace-reader-forward ()
  "The issue l went back from (r)."
  (interactive)
  (agent-workspace--reader-here)
  (unless agent-workspace--reader-forward
    (user-error "No issue to go forward to: r goes forward again after l"))
  (agent-workspace--reader-visit (pop agent-workspace--reader-forward)))

(defun agent-workspace--reader-section-at (&optional pos)
  "The reader's section at POS (point), `story' and the like; nil, none."
  (get-text-property (or pos (point)) 'agent-workspace-reader-section))

(defun agent-workspace-reader-fold ()
  "The section here folded to its heading, or opened (TAB).
Kept so for the issues shown after, while the app is open."
  (interactive)
  (let ((section (or (agent-workspace--reader-section-at)
                     (user-error "Not in a section: TAB on one folds it"))))
    (setq agent-workspace--reader-folded
          (if (memq section agent-workspace--reader-folded)
              (remq section agent-workspace--reader-folded)
            (cons section agent-workspace--reader-folded)))
    (agent-workspace--reader-draw (current-buffer))
    (goto-char (point-min))
    (when-let* ((match (text-property-search-forward 'agent-workspace-reader-section section #'eq)))
      (goto-char (prop-match-beginning match))
      (when-let* ((window (get-buffer-window (current-buffer))))
        (set-window-point window (point))))))

(defun agent-workspace--reader-heading-p (&optional pos)
  "Non-nil if POS (point) is on a section's heading."
  (save-excursion
    (goto-char (or pos (point)))
    (let ((section (agent-workspace--reader-section-at (line-beginning-position))))
      (and section
           (or (= (line-beginning-position) (point-min))
               (not (eq section (agent-workspace--reader-section-at (1- (line-beginning-position))))))))))

(defun agent-workspace--reader-commit (project hash)
  "Commit HASH of PROJECT shown: in Magit, else as git show has it.
Where you came from: the app left, the crew going on.  A user error if
PROJECT has no such commit."
  (let ((default-directory project))
    (unless (eql 0 (process-file "git" nil nil nil "cat-file" "-e" (concat hash "^{commit}")))
      (user-error "No commit %s in %s" hash (abbreviate-file-name project)))
    (when (agent-workspace-frame-p) (agent-workspace-leave t))
    (if (require 'magit nil t)
        (magit-show-commit hash)
      (let ((buffer (get-buffer-create (format "*commit %s*" hash))))
        (with-current-buffer buffer
          (let ((inhibit-read-only t))
            (erase-buffer)
            (process-file "git" nil t nil "show" hash))
          (goto-char (point-min))
          (diff-mode)
          (view-mode))
        (pop-to-buffer buffer)))))

(defun agent-workspace--reader-file (project target)
  "TARGET, (FILE . LINE), shown at its line: FILE from PROJECT's root.
Where you came from (the app left, the crew going on)."
  (let ((file (expand-file-name (car target) project)))
    (unless (file-exists-p file)
      (user-error "No %s in %s" (car target) (abbreviate-file-name project)))
    (let* ((buffer (find-file-noselect file))
           (pos (with-current-buffer buffer
                  (save-restriction
                    (widen)
                    (goto-char (point-min))
                    (forward-line (1- (max 1 (cdr target))))
                    (point)))))
      (with-current-buffer buffer (goto-char pos))
      (pop-to-buffer buffer)
      (when-let* ((window (get-buffer-window buffer)))
        (set-window-point window pos)))))

(defun agent-workspace-reader-follow ()
  "RET: the link here followed; on a section's heading, it folded or opened.
An issue's id shows it here (l comes back), a commit Magit, a file at its
line, a URL the browser."
  (interactive)
  (pcase (get-text-property (point) 'agent-workspace-reader-link)
    (`(issue . ,id) (agent-workspace--reader-visit id))
    (`(commit . ,hash) (agent-workspace--reader-commit agent-workspace--reader-project hash))
    (`(file . ,target) (agent-workspace--reader-file agent-workspace--reader-project target))
    (`(url . ,url) (browse-url url))
    (_ (if (agent-workspace--reader-heading-p)
           (agent-workspace-reader-fold)
         (user-error "No link here: RET follows an issue's id, a commit, a file or a URL")))))

(defun agent-workspace-reader-click (event)
  "A click on a link in the reader (EVENT): it followed, no region left."
  (interactive "e")
  (mouse-set-point event)
  (agent-workspace--click-drop-region event)
  (with-current-buffer (window-buffer (posn-window (event-end event)))
    (agent-workspace-reader-follow)))

(defun agent-workspace-reader-refresh ()
  "The issue fetched again (gr), its branch worked out again."
  (interactive)
  (agent-workspace--reader-here)
  (agent-workspace--reader-fetch-now (current-buffer)))

(defun agent-workspace-reader-comment (text)
  "A comment, TEXT, on the issue here (c): bd comment, as you.
Fetched again once it's in."
  (interactive (list (progn (agent-workspace--reader-here)
                            (read-string (format "Comment on %s: " agent-workspace--reader-id)))))
  (pcase-let ((`(,project . ,id) (agent-workspace--reader-here))
              (buffer (current-buffer)))
    (when (string-blank-p text)
      (user-error "No comment: nothing written"))
    (agent-workspace--bd project (list "comment" id "--json" "--" text)
                         (lambda (json)
                           (if (eq json 'error)
                               (message "bd didn't take the comment: bd comment %s, in the project, says why" id)
                             (message "Commented on %s" id))
                           (when (and (buffer-live-p buffer)
                                      (equal (buffer-local-value 'agent-workspace--reader-id buffer) id))
                             (agent-workspace--reader-fetch-now buffer))))))

(defun agent-workspace-reader-give ()
  "Give the issue here to an agent (t), as t in the issue list does."
  (interactive)
  (pcase-let* ((`(,project . ,_) (agent-workspace--reader-here))
               (issue (or (agent-workspace--reader-issue) (user-error "Not fetched yet"))))
    (agent-workspace--issue-give-to
     project (plist-put (agent-workspace--issue issue) :role
                        (agent-workspace--issue-role project (alist-get 'labels issue))))))

(defun agent-workspace-reader-ask ()
  "Ask the crew's lead about the issue here (#).
The Activity panel's compose line, #LEAD and its id in it."
  (interactive)
  (pcase-let* ((`(,project . ,id) (agent-workspace--reader-here))
               (lead (or (seq-find (lambda (agent) (plist-get (agent-workspace-role agent) :leads))
                                   (agent-workspace--ordered project))
                         (user-error "No lead in the crew to ask about %s: # in the Activity panel writes to anyone" id))))
    (agent-workspace-room-compose (agent-workspace-agent-name lead))
    (unless (save-excursion (goto-char (point-min)) (search-forward id nil t))
      (goto-char (point-max))
      (insert (if (memq (char-before) '(nil ?\s)) "" " ") id ": "))))

(defun agent-workspace-reader-edit ()
  "Edit the issue here (e): `agent-workspace-issue-edit-function'."
  (interactive)
  (pcase-let ((`(,project . ,id) (agent-workspace--reader-here)))
    (unless agent-workspace-issue-edit-function
      (user-error "The reader only reads: set agent-workspace-issue-edit-function to edit %s with e" id))
    (funcall agent-workspace-issue-edit-function id project)))

(defun agent-workspace-reader-review ()
  "The issue's branch's changes (d), since it left the main branch.
In Magit, where you came from (the app left, the crew going on)."
  (interactive)
  (pcase-let* ((`(,project . ,id) (agent-workspace--reader-here))
               (branch (or (plist-get (plist-get agent-workspace--reader-data :branch) :branch)
                           (user-error "%s has no branch" id))))
    (when (agent-workspace-frame-p) (agent-workspace-leave t))
    (agent-workspace-review-branch project branch (or (alist-get 'assignee (agent-workspace--reader-issue)) id))))

(provide 'agent-workspace-issues-reader)

;;; agent-workspace-issues-reader.el ends here
