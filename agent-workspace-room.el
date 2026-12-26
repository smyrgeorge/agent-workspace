;;; agent-workspace-room.el --- The room: one chat for the whole crew  -*- lexical-binding: t; -*-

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

;; The room: one chat for the whole crew, and all it does.  Shown in its
;; Activity panel (activity-pane.el), on the stage, or full size there (V).
;;
;; Two windows:
;; - the feed: a line for each thing that matters, its time, its agent's
;;   avatar, name and role (kept with it: an agent leaves): a turn's answer
;;   (its first lines), an issue filed,
;;   claimed, handed on or closed by an agent (its issues compared, fetched
;;   before and after: issues.el), a ready issue offered, an agent joining,
;;   going home, started again, renamed, leaving, stuck, a hand raised,
;;   messages between agents and the events given them, a monitor firing,
;;   a merge, your messages and where they went (from the compose line, or
;;   typed in an agent's session: yours too).  Each kind of line is talk
;;   (yours, the answers) or the crew's activity, in groups
;;   (`agent-workspace-room-kinds'), for its filters and for other
;;   packages.  Its cursor on its last line, it follows new lines;
;;   elsewhere (scrolled up, a line clicked), it stays where it is, its
;;   cursor on the same line.  F filters it: all, talk only, activity only,
;;   hands, issues, messages, monitors, an agent's.  RET on an issue's line
;;   reads the issue; on another, its agent's pane opens.
;; - the compose line below it, a window of its own (it never scrolls away):
;;   "#ada fix the test" to ada, "#builders ..." to the first free builder (else
;;   queued for the first), "#all ..." to everyone, no # to the selected agent
;;   (its "→ ada" before the text).  Busy, an agent gets it after its turn
;;   (agent-shell's queue), said.  # at its start offers the agents, their roles
;;   and all as it's typed (Corfu; TAB completes it too), a # further on is
;;   text; M-p / M-n your messages; typing "#name " selects that agent.  A
;;   line of text, more as its text needs them (wrapped, its newlines), its
;;   rows the feed's: up to `agent-workspace-compose-max-lines' (5) or half
;;   the panel, scrolling past them; a line again once sent.  The app's own
;;   change, not a border dragged: not laid out again for it, and a layout
;;   keeps it.
;;
;; Kept per project, per machine: .agent-shell/agent-workspace/room.jsonl, its
;; last `agent-workspace-room-kept' entries.
;;
;; Agents don't talk to each other there: only you, and them to you.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'map)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-look)
(declare-function agent-workspace--scaling-heard-h "agent-workspace-scaling-remove")
(declare-function agent-workspace--pad "agent-workspace-branches")
(declare-function agent-workspace--pause-heard-h "agent-workspace-pause")

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--not-sent-by-app "agent-workspace-session")
(declare-function agent-workspace-send "agent-workspace-session")
(declare-function agent-workspace--activity-pane-header "agent-workspace-activity-pane")
(declare-function agent-workspace--activity-pane-killed "agent-workspace-activity-pane")
(declare-function agent-workspace--activity-pane-bring "agent-workspace-activity-pane")
(declare-function agent-workspace--activity-pane-redraw "agent-workspace-activity-pane")
(declare-function agent-workspace--activity-pane-toggle "agent-workspace-activity-pane")

(declare-function agent-shell-subscribe-to "agent-shell")
(declare-function agent-workspace--once-left-text "agent-workspace-once")
(declare-function agent-workspace--once-made-text "agent-workspace-once")
(declare-function agent-workspace-once-p "agent-workspace-once")
(defvar flycheck-global-modes)

;; ====== VARIABLES ======

(defcustom agent-workspace-compose-lines 1
  "The compose line's lines of text, at least: it grows as its text needs."
  :type 'natnum
  :group 'agent-workspace)

(defcustom agent-workspace-compose-max-lines 5
  "The most lines of text the compose line grows to (half the panel at most):
past them, it scrolls."
  :type 'natnum
  :group 'agent-workspace)

(defcustom agent-workspace-room-kept 500
  "How many of the room's entries are kept, per project."
  :type 'natnum
  :group 'agent-workspace)

(defvar agent-workspace-room-mode-map (make-sparse-keymap)
  "Keys in the room's feed, its Activity panel (set in agent-workspace-keys.el).")

(defvar agent-workspace-compose-mode-map (make-sparse-keymap)
  "Keys in the room's compose line (set in agent-workspace-keys.el).")

(defvar-local agent-workspace--room-project nil "In the room's buffers: its project.")
(defvar-local agent-workspace--room-entries nil "In the feed: its entries, the oldest first.")
(defvar-local agent-workspace--room-filter nil
  "In the feed: what it shows (`agent-workspace--room-shown-p').
nil all, `talk', `activity', a group of `agent-workspace-room-kinds'
\(`hand', `issue', `message', `monitor'...), or an agent's name.")
(defvar-local agent-workspace--room-folded nil "In the feed: the threads folded (their ids).")
(defvar-local agent-workspace--room-unfolded nil
  "In the feed: its entries with a long text (:fold) shown whole.")
(defvar-local agent-workspace--room-drawn nil "In the feed: its entries when it was last drawn.")
(defvar-local agent-workspace--room-soon nil
  "In the feed:
a timer drawing it all again in a moment (changes in a burst: once); its
text until then as it was, a post appended to it.")
(defvar-local agent-workspace--room-stale nil
  "In the feed: non-nil, its text is out of date, no window showing it.
Drawn again as one does (`agent-workspace--room-shown-h').")
(defvar-local agent-workspace--room-header-kept nil
  "In the feed: its header line as made, (WIDTH . TEXT), until it changes.")
(defvar-local agent-workspace--compose-history nil "In the compose line: what you sent, the latest first.")
(defvar-local agent-workspace--compose-index -1 "In the compose line: where you are in its history.")
(defvar-local agent-workspace--compose-prompt nil "In the compose line: its prompt, an overlay.")
(defvar-local agent-workspace--turn-text nil "In an agent's session: its turn's answer so far.")

(defconst agent-workspace--room-who-width 20
  "The columns of an entry's name and role, \"grace (investigator)\".
An agent's longer than that is cut, so that every text starts in one
column.")

(defconst agent-workspace--room-indent (+ 1 5 1 2 1 agent-workspace--room-who-width 1)
  "Where an entry's text starts: after its time, avatar, name and role.")

(defvar agent-workspace--room-roles (make-hash-table :test #'equal)
  "Each agent's role as its room last knew it: (PROJECT . NAME) to it.
For what's posted of an agent that just left its crew.")

;; ====== ITS BUFFERS ======

(define-derived-mode agent-workspace-room-mode special-mode "Activity"
  "The room's feed, in its Activity panel: what the crew does and says."
  ;; Drawn again and again: no undo kept of it.
  (buffer-disable-undo)
  (setq-local mode-line-format nil
              tab-line-exclude t
              truncate-lines nil
              word-wrap t
              header-line-format '(:eval (agent-workspace--room-header)))
  (add-hook 'kill-buffer-hook #'agent-workspace--room-killed-h nil t))

(define-derived-mode agent-workspace-compose-mode text-mode "Compose"
  "The room's compose line: RET sends, #name picks who to."
  (setq-local mode-line-format nil
              tab-line-exclude t
              truncate-lines nil
              word-wrap t
              header-line-format '(:eval (agent-workspace--compose-header))
              completion-at-point-functions (list #'agent-workspace--compose-capf))
  ;; No Flycheck (its global mode's), nothing to check: it said so once
  ;; ("no syntax checker supports agent-workspace-compose-mode"). Its
  ;; modes, read in the buffer: here none.
  (setq-local flycheck-global-modes nil)
  (add-hook 'post-command-hook #'agent-workspace--compose-typed nil t)
  (add-hook 'corfu-mode-hook #'agent-workspace--compose-corfu nil t))

(defun agent-workspace--room-name (project what)
  "The name of PROJECT's room's WHAT buffer."
  (format "*%s · %s*" what (file-name-nondirectory (directory-file-name project))))

(defun agent-workspace--room-buffer (project)
  "PROJECT's room's feed (made the first time, its kept entries read).

PROJECT's room's feed (made the first time, its kept entries read), drawn
as it is now (a redraw to come done)."
  (let ((buffer (agent-workspace--room-feed project)))
    (when (or (buffer-local-value 'agent-workspace--room-soon buffer)
              (buffer-local-value 'agent-workspace--room-stale buffer))
      (agent-workspace--room-redraw project))
    buffer))

(defun agent-workspace--room-feed (project)
  "PROJECT's room's feed as it is, made the first time.
Its entries up to date, its text perhaps not yet: a redraw to come
waits (its Activity panel's bar, drawn as each post comes, reads it
without drawing it again each time), and so does one no window shows.
For its entries, its filter or its window; `agent-workspace--room-buffer'
draws it first, for its text."
  (let ((name (agent-workspace--room-name project "activity")))
    (or (seq-find (lambda (buffer) (and (equal (buffer-local-value 'agent-workspace--room-project buffer)
                                               (agent-workspace--root project))
                                        (eq (buffer-local-value 'major-mode buffer) 'agent-workspace-room-mode)))
                  (agent-workspace--app-buffers project))
        (with-current-buffer (generate-new-buffer name)
          (agent-workspace-room-mode)
          (setq agent-workspace--room-project (agent-workspace--root project)
                default-directory (agent-workspace--root project)
                agent-workspace--room-entries (agent-workspace--room-load project))
          (agent-workspace--app-buffer-add project (current-buffer))
          (agent-workspace--room-went-stale (current-buffer))
          (current-buffer)))))

(defun agent-workspace--room-killed-h ()
  "The feed killed (C-x k, any `kill-buffer'): its Activity panel folded.
As TAB folds it (activity-pane.el), the stage again if it was full size.
Nothing while its app closes.  In its `kill-buffer-hook'."
  (when-let* (((not agent-workspace--closing))
              (app (agent-workspace--app agent-workspace--room-project))
              ((fboundp 'agent-workspace--activity-pane-killed)))
    (agent-workspace--activity-pane-killed app)))

(defun agent-workspace--compose-buffer (project)
  "PROJECT's room's compose line (made the first time)."
  (let ((name (agent-workspace--room-name project "compose")))
    (or (seq-find (lambda (buffer) (and (equal (buffer-local-value 'agent-workspace--room-project buffer)
                                               (agent-workspace--root project))
                                        (eq (buffer-local-value 'major-mode buffer) 'agent-workspace-compose-mode)))
                  (agent-workspace--app-buffers project))
        (with-current-buffer (generate-new-buffer name)
          (agent-workspace-compose-mode)
          (setq agent-workspace--room-project (agent-workspace--root project)
                default-directory (agent-workspace--root project))
          (agent-workspace--app-buffer-add project (current-buffer))
          (agent-workspace--compose-prompt-draw)
          (current-buffer)))))

;; ====== KEPT ======

(defun agent-workspace--room-file (project)
  "Where PROJECT's room is kept."
  (expand-file-name ".agent-shell/agent-workspace/room.jsonl" project))

(defun agent-workspace--room-load (project)
  "PROJECT's room's kept entries (the last `agent-workspace-room-kept').

PROJECT's room's kept entries (the last `agent-workspace-room-kept'), the
file trimmed to them if it's longer."
  (let ((file (agent-workspace--room-file project)))
    (when (file-readable-p file)
      (let* ((lines (with-temp-buffer
                      (insert-file-contents file)
                      (split-string (buffer-string) "\n" t)))
             (kept (last lines agent-workspace-room-kept)))
        (when (> (length lines) (length kept))
          (with-temp-file file (insert (string-join kept "\n") "\n")))
        (delq nil (mapcar (lambda (line)
                            (condition-case nil
                                (let ((entry (json-parse-string line :object-type 'plist :null-object nil
                                                                :false-object nil)))
                                  (plist-put entry :kind (intern (or (plist-get entry :kind) "note"))))
                              (error nil)))
                          kept))))))

(defvar agent-workspace--room-id-floors (make-hash-table :test #'equal)
  "A project's highest event and message ids in its kept room.

A project's highest event and message ids in its kept room, as this
Emacs first read them: (:event N :message M).")

(defun agent-workspace-room-id-floor (project key)
  "The highest id of KEY (:event, :message)
in PROJECT's kept room as this Emacs first read it, else 0: a new
event's or message's goes above it, so an old line (its buttons drawn by
id) never names a new one."
  (let* ((root (agent-workspace--root project))
         (floors (or (gethash root agent-workspace--room-id-floors)
                     (puthash root (agent-workspace--room-id-scan project) agent-workspace--room-id-floors))))
    (or (plist-get floors key) 0)))

(defun agent-workspace--room-id-scan (project)
  "PROJECT's kept room's highest event and message ids: (:event N :message M)."
  (let ((event 0) (message 0)
        (file (agent-workspace--room-file project)))
    (when (file-readable-p file)
      (with-temp-buffer
        (insert-file-contents file)
        (goto-char (point-min))
        ;; Keys only: a quote in a text is \" in JSON.
        (while (re-search-forward "\"\\(event\\|message\\)\":\\([0-9]+\\)" nil t)
          (let ((n (string-to-number (match-string 2))))
            (if (equal (match-string 1) "event")
                (setq event (max event n))
              (setq message (max message n)))))))
    (list :event event :message message)))

(defun agent-workspace--room-keep (project entry)
  "ENTRY appended to PROJECT's kept room."
  (let ((file (agent-workspace--room-file project)))
    (condition-case nil
        (progn
          (make-directory (file-name-directory file) t)
          (let ((coding-system-for-write 'utf-8-unix))
            (write-region (concat (json-serialize
                                   ;; nil left out (read back as none, not
                                   ;; "nil"), t as true.
                                   (cl-loop for (key value) on entry by #'cddr
                                            unless (or (memq key '(:answered)) (null value))
                                            append (list key (cond ((eq value t) t)
                                                                   ((symbolp value) (symbol-name value))
                                                                   (t value)))))
                                  "\n")
                          nil file t 'silent)))
      (error nil))))

;; ====== THE FEED ======

(defvar agent-workspace-room-post-functions nil
  "Called with a project and an entry just posted in its room.

Called with a project and an entry just posted in its room: a plist, as
`agent-workspace-room-post' takes it, with its :time.")

(defun agent-workspace--room-role-note (agent)
  "AGENT's role, noted for what's posted of it once it left its crew."
  (puthash (cons (agent-workspace--root (agent-workspace-agent-project agent)) (agent-workspace-agent-name agent))
           (agent-workspace-agent-role agent)
           agent-workspace--room-roles))

(defun agent-workspace--room-role-now (project name)
  "The role of PROJECT's agent NAME, or nil if NAME is none's (\"ci\").
One that left the crew: its role as it left."
  (when name
    (if-let* ((agent (agent-workspace-agent name project)))
        (agent-workspace--room-role-note agent)
      (gethash (cons (agent-workspace--root project) name) agent-workspace--room-roles))))

(defun agent-workspace-room-post (project &rest entry)
  "Post ENTRY in PROJECT's room:
a plist, :kind (you, reply, issue, offer, joined, home, restarted,
renamed, left, stuck, hand, note, event, event-done, monitor: each talk
or the crew's activity, `agent-workspace-room-kinds'), :agent (its name,
an event's source), :role (the agent's: put there when not given, as an
agent that leaves takes it along), :text, :to (who a message of yours, an
event or a monitor's firing went to), :event (an event's id), :monitor (a
monitor's name), :level (a monitor's or an issue's: error, warning), :issue-id
\(the issue an issue's entry is about), :issue (the issue a message's
sender is on), :fold (non-nil: its :text, when long, is folded to its
first lines, TAB showing it whole: a one-job agent's result)."
  (let* ((role (and (not (plist-get entry :role)) (agent-workspace--room-role-now project (plist-get entry :agent))))
         (entry (append (list :time (format-time-string "%H:%M")) entry (and role (list :role role)))))
    (agent-workspace--room-keep project entry)
    (when-let* ((app (agent-workspace--app project))
                (buffer (seq-find (lambda (buffer) (eq (buffer-local-value 'major-mode buffer) 'agent-workspace-room-mode))
                                  (agent-workspace--app-buffers project))))
      (let* ((before (buffer-local-value 'agent-workspace--room-entries buffer))
             (after (last (append before (list entry)) agent-workspace-room-kept))
             (dropped (seq-take before (- (1+ (length before)) (length after)))))
        (with-current-buffer buffer
          (setq agent-workspace--room-entries after))
        ;; Its lines appended, nothing above them changed; else drawn again
        ;; in a moment.  Nobody sees it: once a window shows it.
        (cond ((not (get-buffer-window buffer t))
               (agent-workspace--room-went-stale buffer))
              ((agent-workspace--room-append project buffer entry before dropped))
              (t (agent-workspace--room-redraw-soon project)))
        ;; Its bar's latest line, its header's counts.
        (when (fboundp 'agent-workspace--activity-pane-redraw)
          (agent-workspace--activity-pane-redraw app))))
    (agent-workspace--scaling-heard-h project entry)
    (agent-workspace--pause-heard-h project entry)
    (run-hook-with-args 'agent-workspace-room-post-functions project entry)
    entry))

(defun agent-workspace--room-width (project windows)
  "The width PROJECT's feed is drawn to: the first of WINDOWS's (its own).
None: the stage's in its app's frame (the selected one without), where
its Activity panel goes: the frame's width, the issue list's off; 130 in
a frame 180 wide."
  (if windows
      (window-body-width (car windows))
    (let ((frame (if-let* ((app (agent-workspace--app project))
                           (frame (agent-workspace--app-frame app))
                           ((frame-live-p frame)))
                     frame
                   (selected-frame))))
      (- (window-total-width (frame-root-window frame)) (agent-workspace--issues-width-now frame)))))

(defun agent-workspace--room-append (project buffer entry before dropped)
  "ENTRY, just posted in PROJECT's feed BUFFER, its lines appended.

ENTRY, just posted in PROJECT's feed BUFFER, its lines appended, those of
DROPPED (the oldest, gone from it) deleted; each window following the end
follows it.  Non-nil if done; nil, the feed must be drawn again: drawn from
other entries than BEFORE (the feed's before ENTRY), or a redraw to come,
ENTRY in a thread folded, a thread among DROPPED."
  (with-current-buffer buffer
    (agent-workspace--in-drawing-frame
      (let ((thread (plist-get entry :thread)))
        (when (and (not agent-workspace--room-soon)
                   (not agent-workspace--room-stale)
                   (eq agent-workspace--room-drawn before)
                   (not (and thread (member thread agent-workspace--room-folded)))
                   (not (seq-some (lambda (old) (plist-get old :thread)) dropped)))
          (let* ((inhibit-read-only t)
                 (windows (get-buffer-window-list buffer nil t))
                 (following (seq-filter (lambda (window) (agent-workspace--room-last-line-p (window-point window)))
                                        windows)))
            ;; The oldest gone: their lines, at the top.
            (when dropped
              (save-excursion
                (goto-char (point-min))
                (while (and (not (eobp))
                            (memq (get-text-property (point) 'agent-workspace-entry) dropped))
                  (forward-line 1))
                (delete-region (point-min) (point))))
            (when (agent-workspace--room-shown-p entry agent-workspace--room-filter)
              (save-excursion
                (goto-char (point-max))
                (let ((start (point)))
                  (dolist (line (agent-workspace--room-entry-lines
                                 project entry (agent-workspace--room-width project windows)))
                    (insert line "\n"))
                  (put-text-property start (point) 'agent-workspace-entry entry))))
            (setq agent-workspace--room-drawn agent-workspace--room-entries)
            (dolist (window following)
              (set-window-point window (point-max))
              (with-selected-window window
                (goto-char (point-max))
                (recenter -1)))
            t))))))

(defconst agent-workspace-room-kinds
  '((you . talk) (reply . talk)
    (hand . hand)
    (issue . issue) (offer . issue)
    (event . message) (event-done . message)
    (monitor . monitor)
    (joined . crew) (home . crew) (restarted . crew) (renamed . crew) (left . crew) (stuck . crew)
    (note . note))
  "Each kind of the room's entries, and its group: ((KIND . GROUP)...).
The groups: `talk', yours (sent from the compose line, typed in an
agent's session, answering an agent's message) and the agents' answers;
the crew's activity, the rest: `hand', a hand raised; `issue', what an
agent did to an issue, and a ready one offered; `message', a message
between agents, an event given to one, and what became of either;
`monitor', a monitor firing; `crew', an agent joining, going home,
started again, renamed, leaving, stuck; `note', the rest (a merge, a
loop paused, events paused).  A kind not here is a note.
For the Activity panel's filters (F), and other packages reading the
room (`agent-workspace-room-post-functions').")

(defun agent-workspace-room-group (entry)
  "ENTRY's group, a symbol of `agent-workspace-room-kinds'.
Talk, hand, issue, message, monitor, crew or note.  ENTRY a room's entry
as `agent-workspace-room-post' takes it, its :kind a symbol (read back
from its file, a string too): (:kind reply ...) is talk, (:kind joined
...) crew."
  (let ((kind (plist-get entry :kind)))
    (or (alist-get (if (stringp kind) (intern kind) kind) agent-workspace-room-kinds) 'note)))

(defun agent-workspace-room-activity-p (entry)
  "Non-nil if ENTRY, a room's entry, is the crew's activity, not talk.
Not yours, nor an agent's answer: what it does (`agent-workspace-room-kinds').
What the Activity panel shows filtered to activity (F)."
  (not (eq (agent-workspace-room-group entry) 'talk)))

(defun agent-workspace--room-shown-p (entry filter)
  "Non-nil if ENTRY is shown with FILTER (`agent-workspace--room-filter').
nil, all; `talk' or `activity' (`agent-workspace-room-activity-p'); a
group's name (`hand', `issue'...: `agent-workspace-room-group'); an
agent's name, its lines and those to it."
  (pcase filter
    ('nil t)
    ('activity (agent-workspace-room-activity-p entry))
    ((pred symbolp) (eq (agent-workspace-room-group entry) filter))
    (_ (or (equal (plist-get entry :agent) filter) (equal (plist-get entry :to) filter)))))

(defun agent-workspace--room-foldable-p (entry)
  "Non-nil if ENTRY's text is folded to its first lines, or can be (TAB).
One posted with :fold, its text longer than these."
  (and (plist-get entry :fold)
       (let ((lines (seq-remove #'string-blank-p (split-string (or (plist-get entry :text) "") "\n"))))
         (or (> (length lines) 3)
             (> (length (mapconcat #'string-trim lines " ")) 160)))))

(defun agent-workspace--room-role (project entry)
  "The role of the agent PROJECT's room's ENTRY is about, or nil.
Its own; kept without one, that of the crew's agent of that name."
  (or (plist-get entry :role)
      (when-let* ((name (plist-get entry :agent))
                  (agent (agent-workspace-agent name project)))
        (agent-workspace-agent-role agent))))

(defun agent-workspace--room-who (project entry)
  "The agent PROJECT's room's ENTRY is about: \"ken (reviewer)\".
Its name in its colour (dimmed, no longer in the crew), its role dimmed;
the name alone if its role isn't known, or it's an event's source."
  (let* ((name (plist-get entry :agent))
         (agent (agent-workspace-agent name project))
         (role (agent-workspace--room-role project entry)))
    (concat (if agent (agent-workspace-agent-name-text agent) (propertize name 'face 'shadow))
            (if role (propertize (format " (%s)" role) 'face 'shadow) ""))))

(defun agent-workspace--room-said (project entry)
  "PROJECT's room's ENTRY's text, without the name and role said before it.
\"eve (tester) joined\", after \"eve (tester)\": \"joined\"."
  (string-remove-prefix (format "%s (%s) " (plist-get entry :agent) (agent-workspace--room-role project entry))
                        (or (plist-get entry :text) "")))

(defun agent-workspace--room-entry-lines (project entry _width &optional more)
  "ENTRY's lines in PROJECT's room (wrapped by Emacs, under its text).  MORE:
its thread folded, how many lines of it it stands for.  A long text folded
\(`agent-workspace--room-foldable-p'): its first lines, or all of them, each
under the first, once unfolded."
  (let* ((name (plist-get entry :agent))
         (agent (and name (agent-workspace-agent name project)))
         (kind (plist-get entry :kind))
         (who (cond ((eq kind 'monitor)
                     (concat (agent-workspace-glyph 'monitor 'shadow) " "
                             (agent-workspace--pad (propertize (or (plist-get entry :monitor) "") 'face 'shadow)
                                                    agent-workspace--room-who-width)))
                    ((eq kind 'you) (concat "   " (agent-workspace--pad (propertize "you" 'face 'bold)
                                                                        agent-workspace--room-who-width)))
                    (name (concat (if agent
                                      (agent-workspace-agent-avatar agent)
                                    (propertize (concat "▌" (upcase (substring name 0 1))) 'face 'shadow))
                                  " "
                                  (agent-workspace--pad (agent-workspace--fit (agent-workspace--room-who project entry)
                                                                              agent-workspace--room-who-width)
                                                        agent-workspace--room-who-width)))
                    (t (make-string (+ 3 agent-workspace--room-who-width) ?\s))))
         (lead (pcase kind
                 ('you (concat (propertize "→ " 'face 'shadow)
                               (propertize (or (plist-get entry :to) "") 'face 'bold) " "))
                 ('reply (propertize "↳ " 'face 'shadow))
                 ('hand (agent-workspace-glyph 'hand 'warning))
                 ('stuck (agent-workspace-glyph 'stuck 'error))
                 ('issue (propertize "◆ " 'face 'shadow))
                 ('event (concat (propertize "✉ → " 'face 'shadow)
                                 (propertize (or (plist-get entry :to) "") 'face 'bold) " "))
                 ('event-done (propertize "✉ " 'face 'shadow))
                 ('offer (propertize "◆ " 'face 'shadow))
                 (_ "")))
         ;; Several lines (an event's log, a message): its first, on one, as
         ;; a reply's; kept whole.
         (foldable (agent-workspace--room-foldable-p entry))
         (said (agent-workspace--room-said project entry))
         (whole (and foldable (memq entry agent-workspace--room-unfolded)
                     (split-string (string-trim said) "\n")))
         (text (cond (whole (car whole))
                     ((or foldable (string-search "\n" said)) (agent-workspace--first-lines said))
                     (t said)))
         (text (pcase kind
                 ;; A one-job agent's result as it leaves: read, not dimmed.
                 ((and 'left (guard (plist-get entry :fold))) text)
                 ((or 'joined 'home 'restarted 'renamed 'left 'note 'event-done) (propertize text 'face 'shadow))
                 ('stuck (propertize text 'face 'error))
                 ('hand (propertize text 'face 'warning))
                 ;; A monitor's: its failures and what it tells you stand out;
                 ;; an issue's, an agent holding two.
                 ((or 'monitor 'issue) (pcase (plist-get entry :level)
                                         ((or 'error "error") (propertize text 'face 'error))
                                         ((or 'warning "warning") (propertize text 'face 'warning))
                                         (_ text)))
                 (_ text)))
         ;; The issue its sender is on (a message between agents).
         (text (if-let* ((issue (plist-get entry :issue)))
                   (concat text (propertize (concat " · " issue) 'face 'shadow))
                 text))
         (text (if (and foldable (not whole))
                   (concat text (propertize "  ▸ more (TAB)" 'face 'shadow))
                 text))
         (text (if more
                   (concat text (propertize (format "  ▸ %d more (TAB)" more) 'face 'shadow))
                 text))
         (first (concat " " (propertize (or (plist-get entry :time) "") 'face 'shadow) " " who " " lead text)))
    (mapcar
     ;; Each line wraps under the text's column, its buttons' too.
     (lambda (line)
       (if (get-text-property 0 'wrap-prefix line)
           line
         (propertize line 'wrap-prefix (make-string agent-workspace--room-indent ?\s))))
     (delq nil
          (append
           (list (propertize first 'agent-workspace-entry entry
                             'wrap-prefix (make-string agent-workspace--room-indent ?\s)))
           ;; The rest of a long text unfolded.
           (mapcar (lambda (line) (concat (make-string agent-workspace--room-indent ?\s) line)) (cdr whole))
           (list
                ;; A hand's buttons, while it's raised (hands.el).
                (and (eq kind 'hand) (fboundp 'agent-workspace--room-hand-line)
                     (agent-workspace--room-hand-line project entry))
                ;; A ready issue offered to a free agent (handover.el).
                (and (eq kind 'offer) (fboundp 'agent-workspace--room-offer-line)
                     (agent-workspace--room-offer-line project entry))
                ;; A queued event's buttons, while it waits (inbox.el).
                (and (eq kind 'event) (fboundp 'agent-workspace--room-event-line)
                     (agent-workspace--room-event-line project entry))))))))

(defun agent-workspace--room-redraw (project)
  "PROJECT's room's feed drawn again.
Each window showing it: its cursor on the last line, it follows the end;
else it stays where it was, its start and its cursor on the same lines,
kept by their entries (positions shift: the oldest entries dropped, a
thread folded, a hand's buttons gone)."
  (when-let* ((buffer (seq-find (lambda (buffer) (eq (buffer-local-value 'major-mode buffer) 'agent-workspace-room-mode))
                                (agent-workspace--app-buffers project))))
    (with-current-buffer buffer
      (agent-workspace--in-drawing-frame
        (when (timerp agent-workspace--room-soon) (cancel-timer agent-workspace--room-soon))
        (setq agent-workspace--room-soon nil
              agent-workspace--room-stale nil)
        (let* ((windows (get-buffer-window-list buffer nil t))
               (places (mapcar (lambda (window)
                                 (list window
                                       (agent-workspace--room-last-line-p (window-point window))
                                       (agent-workspace--room-mark (window-start window))
                                       (agent-workspace--room-mark (window-point window))))
                               windows))
               (drawn (make-hash-table :test #'eq))
               (inhibit-read-only t)
               (width (agent-workspace--room-width project windows)))
          (erase-buffer)
          (let ((seen nil))
            (dolist (entry agent-workspace--room-entries)
              (when (agent-workspace--room-shown-p entry agent-workspace--room-filter)
                (let* ((thread (plist-get entry :thread))
                       (folded (and thread (member thread agent-workspace--room-folded)))
                       (start (point)))
                  ;; A folded thread: its first line only, saying how many more.
                  (unless (and folded (member thread seen))
                    (when thread (push thread seen))
                    (dolist (line (agent-workspace--room-entry-lines
                                   project entry width
                                   (and folded
                                        (1- (seq-count (lambda (other) (equal (plist-get other :thread) thread))
                                                       agent-workspace--room-entries)))))
                      (insert line "\n"))
                    ;; Each of its lines carries it: where a window is, kept by it.
                    (put-text-property start (point) 'agent-workspace-entry entry)
                    (puthash entry (cons start (point)) drawn))))))
          (setq agent-workspace--room-drawn agent-workspace--room-entries)
          (pcase-dolist (`(,window ,following ,start ,point) places)
            (if following
                (progn
                  (set-window-point window (point-max))
                  (with-selected-window window
                    (goto-char (point-max))
                    (recenter -1)))
              ;; Both put back, its start forced: redisplay has no reason to
              ;; move it (its cursor is on the screen).
              (set-window-point window (agent-workspace--room-find point drawn))
              (set-window-start window (agent-workspace--room-find start drawn)))))))
    ;; Its panel's bar and header: hands answered, events gone, a rename.
    (when-let* ((app (agent-workspace--app project))
                ((fboundp 'agent-workspace--activity-pane-redraw)))
      (agent-workspace--activity-pane-redraw app))))

(defun agent-workspace--room-redraw-soon (project)
  "PROJECT's feed drawn again in a moment.

PROJECT's feed drawn again in a moment (changes in a burst, posts among
them: once); at once if it's asked for meanwhile
\(`agent-workspace--room-buffer').  No window showing it then: drawn once
one does, only its panel's bar drawn now."
  (when-let* ((buffer (seq-find (lambda (buffer) (eq (buffer-local-value 'major-mode buffer) 'agent-workspace-room-mode))
                                (agent-workspace--app-buffers project))))
    (with-current-buffer buffer
      (unless agent-workspace--room-soon
        (setq agent-workspace--room-soon
              (run-at-time 0 nil (lambda ()
                                   (when (buffer-live-p buffer)
                                     (agent-workspace--room-redraw-shown project buffer)))))))))

(defun agent-workspace--room-redraw-shown (project buffer)
  "PROJECT's feed BUFFER drawn again if a window shows it, else stale."
  (if (get-buffer-window buffer t)
      (agent-workspace--room-redraw project)
    (with-current-buffer buffer
      (setq agent-workspace--room-soon nil))
    (agent-workspace--room-went-stale buffer)
    ;; Its bar is on the stage without it: a hand answered, an event gone.
    (when-let* ((app (agent-workspace--app project))
                ((fboundp 'agent-workspace--activity-pane-redraw)))
      (agent-workspace--activity-pane-redraw app))))

(defun agent-workspace--room-went-stale (buffer)
  "The feed BUFFER out of date: drawn again as a window shows it."
  (with-current-buffer buffer
    (setq agent-workspace--room-stale t)
    (add-hook 'window-buffer-change-functions #'agent-workspace--room-shown-h nil t)))

(defun agent-workspace--room-shown-h (window)
  "The feed now shown in WINDOW: drawn, if it's stale.
Buffer-local in `window-buffer-change-functions', added as it went stale
\(`agent-workspace--room-went-stale')."
  (when (and agent-workspace--room-stale
             ;; Run too for the buffer a window showed before.
             (eq (window-buffer window) (current-buffer)))
    (agent-workspace--room-redraw agent-workspace--room-project)))

(defun agent-workspace--room-last-line-p (position)
  "Non-nil if POSITION is on the feed's last line (or after it):
there, a window follows new lines."
  (>= position (save-excursion (goto-char (max (point-min) (1- (point-max))))
                               (line-beginning-position))))

(defun agent-workspace--room-mark (position)
  "POSITION in the feed, by its entry:
\(ENTRY OFFSET . LATER), OFFSET in ENTRY's lines, LATER the entries after
it when it was drawn; nil, none there (the end)."
  (when-let* ((entry (get-text-property position 'agent-workspace-entry)))
    (let ((start (if (and (> position (point-min))
                          (eq (get-text-property (1- position) 'agent-workspace-entry) entry))
                     (previous-single-property-change position 'agent-workspace-entry nil (point-min))
                   position)))
      (cl-list* entry (- position start) (cdr (memq entry agent-workspace--room-drawn))))))

(defun agent-workspace--room-find (mark drawn)
  "Where MARK (`agent-workspace--room-mark')
is in the feed drawn again, DRAWN its entries' places (ENTRY to (START
. END)): the same offset in its entry (its lines shorter now, the start
of its last one); its entry gone, the nearest one after it; none, the
end."
  (pcase-let ((`(,entry ,offset . ,later) mark))
    (if-let* ((place (and entry (gethash entry drawn))))
        (let ((at (+ (car place) offset)))
          (if (< at (cdr place))
              at
            (save-excursion (goto-char (1- (cdr place))) (line-beginning-position))))
      (or (seq-some (lambda (other) (car (gethash other drawn))) later)
          (point-max)))))

(defun agent-workspace--room-filter-text (filter)
  "FILTER, as `agent-workspace--room-filter' has it, in words.
\"all\", \"talk\", \"hands\", \"issues\", \"ada's\"."
  (pcase filter
    ('nil "all")
    ((or 'talk 'activity) (symbol-name filter))
    ((pred symbolp) (concat (symbol-name filter) "s"))
    (name (concat name "'s"))))

(defun agent-workspace--room-header ()
  "The feed's header line: its Activity panel's line, in its window's width.
Its filter in it (activity-pane.el's `agent-workspace--activity-pane-line').
Made again once it changes (`agent-workspace--room-header-stale')."
  (when-let* ((project agent-workspace--room-project)
              ((fboundp 'agent-workspace--activity-pane-header)))
    (let ((width (window-total-width)))
      (if (eql (car agent-workspace--room-header-kept) width)
          (cdr agent-workspace--room-header-kept)
        (cdr (setq agent-workspace--room-header-kept
                   (cons width (agent-workspace--activity-pane-header project width))))))))

(defun agent-workspace--room-header-stale (project)
  "PROJECT's feed's header line made again as it's next shown."
  (when-let* ((buffer (seq-find (lambda (buffer) (eq (buffer-local-value 'major-mode buffer) 'agent-workspace-room-mode))
                                (agent-workspace--app-buffers project))))
    (with-current-buffer buffer
      (setq agent-workspace--room-header-kept nil))
    (force-mode-line-update t)))

;; ====== WHAT GOES IN IT ======

(defun agent-workspace--room-changed-h (agent what)
  "AGENT's WHAT, said in its room.  In `agent-workspace-change-functions'."
  (let ((project (agent-workspace-agent-project agent))
        (name (agent-workspace-agent-name agent)))
    ;; Its lines above as they read now: its name and colour, a lookup by
    ;; name (a rename, an agent gone or made), its buttons.
    (when (memq what '(created renamed forgotten colour))
      (agent-workspace--room-redraw-soon project))
    ;; Out of the crew by now, its role isn't found there; one at home says
    ;; nothing as it leaves, nor as its role changes.
    (when (memq what '(role forgotten))
      (agent-workspace--room-role-note agent))
    (pcase what
      ('created
       (agent-workspace-room-post project :kind 'joined :agent name
                                  :again (and (bound-and-true-p agent-workspace--crew-loading) t)
                                  :text (if (agent-workspace-once-p agent)
                                            (agent-workspace--once-made-text agent)
                                          (format "%s (%s) %s · %s ⑂ %s" name (agent-workspace-agent-role agent)
                                                  (if (bound-and-true-p agent-workspace--crew-loading)
                                                      "back, fresh" "joined")
                                                  (directory-file-name
                                                   (file-relative-name (or (agent-workspace-agent-worktree agent) project)
                                                                       project))
                                                  (or (agent-workspace-agent-branch agent) ""))))
       (agent-workspace--compose-prompt-draw project))
      ('renamed (agent-workspace-room-post project :kind 'renamed :agent name :text (format "now %s" name)))
      ;; Before once.el forgets its job (its handler comes after).
      ('forgotten (if (agent-workspace-once-p agent)
                      (agent-workspace-room-post project :kind 'left :agent name :fold t
                                                 :text (agent-workspace--once-left-text agent))
                    (agent-workspace-room-post project :kind 'left :agent name :text "left the crew")))
      ('session
       (when (agent-workspace--room-seen-p agent)
         (agent-workspace-room-post project :kind 'restarted :agent name
                                    :text (concat "started again, fresh"
                                                  (and agent-workspace--restart-why
                                                       (concat ": " agent-workspace--restart-why)))))))))

(defvar agent-workspace--room-sessions (make-hash-table :test #'eq :weakness 'key)
  "The agents that had a session already: a new one is said as started again.")

(defun agent-workspace--room-seen-p (agent)
  "Non-nil if AGENT had a session before (noted now)."
  (prog1 (gethash agent agent-workspace--room-sessions)
    (puthash agent t agent-workspace--room-sessions)))

(defun agent-workspace--room-hand-h (agent)
  "AGENT raised its hand (a request, a second one too):
said, a line of its own, its buttons under it while it's the one waiting
\(a hand before it, its buttons gone).  In
`agent-workspace-hand-functions'."
  (let ((project (agent-workspace-agent-project agent)))
    (agent-workspace-room-post project
                               :kind 'hand :agent (agent-workspace-agent-name agent)
                               :text (agent-workspace-state-text agent)
                               :ask (and (fboundp 'agent-workspace--ask-key)
                                         (agent-workspace--ask-key (agent-workspace-agent-ask agent))))
    (agent-workspace--room-redraw-soon project)))


(defun agent-workspace--room-state-h (agent old new)
  "AGENT's state changed from OLD to NEW:
a hand raised, gone home, stuck, said.  In
`agent-workspace-state-change-functions'."
  (let ((project (agent-workspace-agent-project agent))
        (name (agent-workspace-agent-name agent)))
    (pcase new
      ;; A hand raised: said for each request (`agent-workspace-hand-functions').
      ('hand)
      ('home (unless (eq old 'home)
               (agent-workspace-room-post project :kind 'home :agent name :text "went home")))
      (_ (when (and (eq old 'hand) (agent-workspace--app project))
           ;; A hand answered (here or elsewhere): its buttons go.
           (agent-workspace--room-redraw-soon project))))
    (pcase new
      ('stuck (agent-workspace-room-post project :kind 'stuck :agent name
                                         :text (concat "stuck"
                                                       (if-let* ((error (agent-workspace-agent-error agent)))
                                                           (concat ": " (car (split-string error "\n")))
                                                         "")))))))

(defun agent-workspace--room-watch (agent buffer)
  "AGENT's session BUFFER followed:
what you send it there (typed in it, an answer on its canvas) and its
turn's answer, said in its room.  In
`agent-workspace-session-functions'."
  (let ((project (agent-workspace-agent-project agent))
        (name (agent-workspace-agent-name agent)))
    (agent-shell-subscribe-to
     :shell-buffer buffer
     :on-event
     (lambda (event)
       (pcase (alist-get :event event)
         ('input-submitted
          (setq agent-workspace--turn-text nil)
          ;; Yours, but what the app sent it (session.el): that the room
          ;; said already (the compose line's), or it isn't yours. Queued,
          ;; said as it's sent.
          (when-let* ((prompt (map-nested-elt event '(:data :prompt)))
                      ((stringp prompt))
                      (yours (agent-workspace--not-sent-by-app buffer prompt)))
            (agent-workspace-room-post project :kind 'you :to (agent-workspace-agent-name agent)
                                       :text (agent-workspace--yours-lines yours))))
         ('agent-message-chunk
          (when-let* ((chunk (map-nested-elt event '(:data :text-chunk))))
            (setq agent-workspace--turn-text (concat agent-workspace--turn-text chunk))))
         ('turn-complete
          (let ((text (string-trim (or agent-workspace--turn-text ""))))
            (setq agent-workspace--turn-text nil)
            (unless (string-empty-p text)
              (agent-workspace-room-post project :kind 'reply :agent name
                                         :text (agent-workspace--first-lines text))))))))))

(defun agent-workspace--first-lines (text)
  "TEXT's first lines, on one: at most 160 characters."
  (let* ((lines (seq-take (seq-remove #'string-empty-p (mapcar #'string-trim (split-string text "\n"))) 3))
         (line (string-join lines " ")))
    (if (> (length line) 160) (concat (substring line 0 159) "…") line)))

(defun agent-workspace--yours-lines (prompt)
  "What the room says of PROMPT, sent in an agent's session:
an answer on its canvas (Agent UI's \"Answer to choice ID (QUESTION):
A\"), its first line; else its first lines, as a reply's."
  (agent-workspace--first-lines
   (if (string-prefix-p "Answer to " prompt) (car (split-string prompt "\n")) prompt)))

;; ====== WHAT AGENTS DID TO ISSUES ======
;; The crew's issues as fetched (issues.el: after an agent's bd command, at
;; its turn's end) compared with the fetch before: what changed, and whose it
;; was, as the issues say it, never as a command looked. The first fetch after
;; the app opens is the baseline.

(declare-function agent-workspace-label-role "agent-workspace-handover")

(defvar-local agent-workspace--room-issues nil
  "In the feed:
the crew's issues as last fetched (issues.el's :issues), and when the
first fetch was, the baseline (`float-time'): (TIME . ISSUES); nil
before it.")

(defun agent-workspace--issue-new-p (issue since)
  "Non-nil if ISSUE was made since SINCE (`float-time', a minute's leeway):
not one reopened.  No SINCE, or no date it has: made since."
  (or (not since)
      (not (plist-get issue :created))
      (condition-case nil
          (>= (float-time (date-to-time (plist-get issue :created))) (- since 60))
        (error t))))

(defun agent-workspace--handed-to (project name removed added)
  "The role an issue was handed to by the agent NAME of PROJECT's crew.

The role an issue was handed to by the agent NAME of PROJECT's crew, its
labels REMOVED and ADDED: one of NAME's role's labels removed, one of
another role's added (handover.el's way).  That role, or nil."
  (when-let* ((agent (agent-workspace-agent name project))
              (role (agent-workspace-agent-role agent))
              ((seq-some (lambda (label) (equal (agent-workspace-label-role project label) role)) removed)))
    (seq-some (lambda (label)
                (let ((to (agent-workspace-label-role project label)))
                  (and to (not (equal to role)) to)))
              added)))

(defun agent-workspace--issues-said (project before after &optional actor since)
  "What PROJECT's crew did to its issues between two fetches.

What PROJECT's crew did to its issues between two fetches, BEFORE and
AFTER (issues.el's :issues): (NAME . TEXT) each, NAME an agent of the crew,
TEXT what the room says, in AFTER's order, its issue's id its
`agent-workspace-issue-id' property.  ACTOR: the agent whose bd
command led to AFTER, its name.  SINCE: when the first fetch was (an issue
made before it, new to AFTER, was reopened: not filed).  What's no agent's
\(you, another program) isn't said:
- filed: an issue new to AFTER, by its creator (created_by): \"filed: TITLE\";
- claimed: in progress now, by its assignee: \"claimed ID\";
- handed on, while agents may talk (`agent-workspace-agents-talk'): open
  again, its label moved from the role of its agent (its assignee before;
  no one's, ACTOR) to another role's: \"handed ID to the builders\"
  unassigned, \"handed ID back to ken\" assigned to ken;
- labelled: a label added otherwise, by ACTOR: \"labelled ID build\";
- closed: by its assignee (no one's, ACTOR): \"closed ID\";
- holding more than one: an agent of the crew with two or more issues in
  progress, assigned to it, one of them not before: \"holds 2 issues:
  p-1, p-2\", those it held before first, its id the first new one's,
  its `agent-workspace-level' property `warning'.  Said as it takes one
  more, not again while it holds the same.
An issue assigned to someone outside the crew is theirs: not said."
  (let* ((crew (lambda (name)
                 (and (stringp name) (not (string-empty-p name)) (agent-workspace-agent name project) name)))
         ;; Whose an issue is: its assignee's, if it has one; else ACTOR's.
         (whose (lambda (&rest assignees)
                  (if-let* ((name (seq-find (lambda (name) (and (stringp name) (not (string-empty-p name))))
                                            assignees)))
                      (funcall crew name)
                    (funcall crew actor))))
         (said nil))
    (dolist (issue after)
      (let* ((id (plist-get issue :id))
             (said-before said)
             (old (seq-find (lambda (old) (equal (plist-get old :id) id)) before))
             (status (plist-get issue :status)))
        (if (not old)
            (when-let* ((by (funcall crew (plist-get issue :created-by)))
                        ((agent-workspace--issue-new-p issue since)))
              (push (cons by (format "filed: %s" (plist-get issue :title))) said))
          (let* ((was (plist-get old :status))
                 (assignee (funcall crew (plist-get issue :assignee)))
                 (by (funcall whose (plist-get old :assignee)))
                 (added (seq-difference (plist-get issue :labels) (plist-get old :labels)))
                 (removed (seq-difference (plist-get old :labels) (plist-get issue :labels)))
                 (handed (and agent-workspace-agents-talk by added removed (eq status 'open)
                              (agent-workspace--handed-to project by removed added))))
            (when (and assignee (eq status 'in_progress) (not (eq was 'in_progress)))
              (push (cons assignee (format "claimed %s" id)) said))
            (cond
             (handed
              (push (cons by (let ((to (plist-get issue :assignee)))
                               (if (and to (not (string-empty-p to)))
                                   (format "handed %s back to %s" id to)
                                 (format "handed %s to the %ss" id handed))))
                    said))
             ((and added (funcall crew actor))
              (push (cons actor (format "labelled %s %s" id (string-join added ", "))) said)))
            (when (and (eq status 'closed) (not (eq was 'closed)))
              (when-let* ((by (funcall whose (plist-get issue :assignee) (plist-get old :assignee))))
                (push (cons by (format "closed %s" id)) said)))))
        ;; Each said of it carries its id: RET on its line reads it.
        (cl-loop for each on said until (eq each said-before)
                 do (put-text-property 0 (length (cdar each)) 'agent-workspace-issue-id id (cdar each)))))
    ;; An agent holds one issue at a time (what it's told): one that took
    ;; another while holding one said, once.
    (dolist (agent (agent-workspace-agents project))
      (let* ((name (agent-workspace-agent-name agent))
             (held (lambda (issues)
                     (seq-keep (lambda (issue)
                                 (and (eq (plist-get issue :status) 'in_progress)
                                      (equal (plist-get issue :assignee) name)
                                      (plist-get issue :id)))
                               issues)))
             (was (funcall held before))
             (now (funcall held after))
             (new (seq-difference now was)))
        (when (and (cdr now) new)
          (push (cons name (propertize (format "holds %d issues: %s" (length now)
                                               (string-join (append (seq-intersection now was) new) ", "))
                                       'agent-workspace-issue-id (car new)
                                       'agent-workspace-level 'warning))
                said))))
    (nreverse said)))

(defun agent-workspace--room-issues-h (project data)
  "PROJECT's issues just fetched (DATA, issues.el's):
what its agents did to them since the fetch before, said in its room;
the first fetch, the baseline, says nothing.  In
`agent-workspace-issues-fetched-functions'."
  (unless (plist-get data :error)
    (with-current-buffer (agent-workspace--room-feed project)
      (let ((before agent-workspace--room-issues))
        (setq agent-workspace--room-issues (cons (or (car before) (float-time)) (plist-get data :issues)))
        (when before
          (pcase-dolist (`(,name . ,text) (agent-workspace--issues-said project (cdr before) (plist-get data :issues)
                                                                         (plist-get data :actor) (car before)))
            (agent-workspace-room-post project :kind 'issue :agent name :text (substring-no-properties text)
                                       :issue-id (get-text-property 0 'agent-workspace-issue-id text)
                                       :level (get-text-property 0 'agent-workspace-level text))))))))


;; ====== THE COMPOSE LINE ======

(defun agent-workspace--compose-target (project)
  "Who a message without # goes to: PROJECT's selected agent."
  (when-let* ((app (agent-workspace--app project)))
    (agent-workspace--app-selected app)))

(defun agent-workspace--compose-prompt-draw (&optional project)
  "The compose line's prompt drawn again (PROJECT's, else this buffer's):
\"→ ada \" before its text."
  (when-let* ((buffer (if project
                          (seq-find (lambda (buffer) (eq (buffer-local-value 'major-mode buffer)
                                                         'agent-workspace-compose-mode))
                                    (agent-workspace--app-buffers project))
                        (current-buffer))))
    (with-current-buffer buffer
      (unless (overlayp agent-workspace--compose-prompt)
        (setq agent-workspace--compose-prompt (make-overlay (point-min) (point-min) nil nil t)))
      (move-overlay agent-workspace--compose-prompt (point-min) (point-min))
      (let ((target (agent-workspace--compose-target agent-workspace--room-project)))
        (overlay-put agent-workspace--compose-prompt 'before-string
                     (concat " " (propertize "→ " 'face 'shadow)
                             (if target (agent-workspace-agent-name-text target) (propertize "nobody yet" 'face 'shadow))
                             " "))))))

(defun agent-workspace--compose-header ()
  "The compose line's header line: its hints."
  (propertize "  #name  #role  #all  ·  RET send  TAB complete  M-p / M-n history" 'face 'shadow))

(defun agent-workspace--compose-typed ()
  "After a command in the compose line: \"#name \" typed selects that agent;
the line sized to its text."
  (save-excursion
    (goto-char (point-min))
    (when (looking-at "#\\([a-z][a-z0-9-]*\\) ")
      (when-let* ((agent (agent-workspace-agent (match-string 1) agent-workspace--room-project)))
        (unless (eq agent (agent-workspace--compose-target agent-workspace--room-project))
          (agent-workspace--select-in-panel agent)
          (agent-workspace--compose-prompt-draw)))))
  (when-let* ((window (get-buffer-window (current-buffer))))
    (agent-workspace--compose-fit-own window)))

(defun agent-workspace--compose-corfu ()
  "With Corfu, in the compose line:
# opens its completion as it's typed, not after `corfu-auto-prefix' more
  characters, and what follows narrows it at once.  Corfu's settings
  elsewhere stay.  In its `corfu-mode-hook' there: Corfu loads its auto
  completion as it turns on."
  (when (boundp 'corfu-auto-trigger)
    (setq-local corfu-auto-trigger "#"
                corfu-auto-delay 0.05)))

(defun agent-workspace--compose-capf ()
  "Completion for # at the start of the compose line, where it picks who to.

Completion for # at the start of the compose line, where it picks who to
\(a # further on is text): the agents, their roles, all.  Taking one adds its
space: \"#ada \" selects ada."
  (let ((start (save-excursion (skip-chars-backward "a-z0-9-") (point))))
    (when (and (eq (char-before start) ?#)
               (string-blank-p (buffer-substring-no-properties (point-min) (1- start))))
      (let* ((project agent-workspace--room-project)
             (agents (agent-workspace-agents project))
             (roles (delete-dups (mapcar (lambda (agent) (concat (agent-workspace-agent-role agent) "s")) agents))))
        (list start (point) (append (mapcar #'agent-workspace-agent-name agents) roles '("all"))
              :annotation-function
              (lambda (candidate)
                (if-let* ((agent (agent-workspace-agent candidate project)))
                    (format "  %s · %s" (agent-workspace-agent-role agent) (agent-workspace-state-text agent))
                  (if (equal candidate "all") "  everyone" "  its first free one")))
              ;; Corfu: the list whatever's typed after the #, none or more.
              :company-prefix-length t
              :exit-function
              (lambda (_candidate status)
                (when (eq status 'finished)
                  (if (eq (char-after) ?\s) (forward-char) (insert " "))))
              :exclusive 'no)))))

(defun agent-workspace--recipients (project text)
  "Who TEXT goes to in PROJECT's crew, and what's left of it:
\(AGENTS . MESSAGE), or (nil . WHY)."
  (let ((agents (agent-workspace--ordered project)))
    (if (string-match "\\`#\\([a-z][a-z0-9-]*\\)\\s-*" text)
        (let ((name (match-string 1 text))
              (message (string-trim (substring text (match-end 0)))))
          (cond
           ((equal name "all")
            (if-let* ((awake (seq-filter #'agent-workspace-live-p agents)))
                (cons awake message)
              (cons nil "Nobody awake to send it to")))
           ((agent-workspace-agent name project) (cons (list (agent-workspace-agent name project)) message))
           ((let ((role (string-remove-suffix "s" name)))
              (when-let* ((of (seq-filter (lambda (agent) (equal (agent-workspace-agent-role agent) role)) agents)))
                (cons (list (or (seq-find (lambda (agent) (memq (agent-workspace-agent-state agent) '(desk done waiting nap))) of)
                                (seq-find #'agent-workspace-live-p of)
                                (car of)))
                      message))))
           (t (cons nil (format "No agent or role named %s" name)))))
      (if-let* ((target (agent-workspace--compose-target project)))
          (cons (list target) (string-trim text))
        (cons nil "No agent yet: c makes one")))))

(defun agent-workspace-recipients (project text)
  "Who TEXT goes to in PROJECT's crew, as the compose line sends it.

Who TEXT goes to in PROJECT's crew, as the Activity panel's compose line
sends it, and the message left: (AGENTS . MESSAGE), or (nil . WHY).
TEXT starting #NAME, the agent NAME; #ROLEs, the first free agent of
ROLE (\"#builders\"), else its first awake, else its first; #all, every
agent awake; no #, the agent selected in its app.
\"#ken fix it\": ((ken) . \"fix it\");
\"#nobody hi\": (nil . \"No agent or role named nobody\")."
  (agent-workspace--recipients project text))

(defun agent-workspace-compose-send ()
  "Send what's in the compose line (see the top of this file)."
  (interactive)
  (let* ((project agent-workspace--room-project)
         (text (string-trim (buffer-string))))
    (unless (string-empty-p text)
      (pcase-let ((`(,agents . ,message) (agent-workspace--recipients project text)))
        (cond
         ((null agents) (user-error "%s" message))
         ((string-empty-p message) (user-error "Nothing to send"))
         (t
          (let ((how (mapcar (lambda (agent)
                               (cons agent (condition-case err
                                               (agent-workspace-send agent message :submit t)
                                             (user-error (error-message-string err)))))
                             agents)))
            (agent-workspace-room-post
             project :kind 'you :to (if (cdr agents) "all" (agent-workspace-agent-name (car agents)))
             :text (concat message
                           (let ((queued (seq-filter (lambda (entry) (eq (cdr entry) 'queued)) how))
                                 (failed (seq-filter (lambda (entry) (stringp (cdr entry))) how)))
                             (concat
                              (if queued (format "  (queued for %s: busy)"
                                                 (mapconcat (lambda (e) (agent-workspace-agent-name (car e))) queued ", "))
                                "")
                              (if failed (format "  (not sent: %s)" (mapconcat #'cdr failed "; ")) "")))))
            (push text agent-workspace--compose-history)
            (setq agent-workspace--compose-index -1)
            (when (= (length agents) 1) (agent-workspace--select-in-panel (car agents)))
            (let ((inhibit-read-only t)) (erase-buffer))
            (agent-workspace--compose-prompt-draw))))))))

(defun agent-workspace-compose-previous (&optional n)
  "Your previous message (N: that many back)."
  (interactive "p")
  (let ((i (max -1 (min (1- (length agent-workspace--compose-history))
                        (+ agent-workspace--compose-index (or n 1))))))
    (setq agent-workspace--compose-index i)
    (erase-buffer)
    (when (>= i 0) (insert (nth i agent-workspace--compose-history)))))

(defun agent-workspace-compose-next (&optional n)
  "Your next message (N: that many on)."
  (interactive "p")
  (agent-workspace-compose-previous (- (or n 1))))

;; ====== ITS HEIGHT ======

(defun agent-workspace--compose-text-lines (window)
  "The lines WINDOW's text, the compose line's, takes as shown:
wrapped, its newlines (a last one too)."
  (with-current-buffer (window-buffer window)
    (count-screen-lines (point-min) (point-max) t window)))

(defun agent-workspace--compose-lines (window)
  "The lines of text WINDOW, the compose line's, is to show:
its text's (`agent-workspace--compose-text-lines'), at least
`agent-workspace-compose-lines', at most
`agent-workspace-compose-max-lines' or as many as keep it within half
the room (its feed and it)."
  (let* ((feed (window-prev-sibling window))
         (room (+ (window-pixel-height window) (if feed (window-pixel-height feed) 0)))
         (chrome (- (window-pixel-height window) (window-body-height window t)))
         (half (/ (- (/ room 2) chrome) (window-default-line-height window))))
    (max agent-workspace-compose-lines
         (min (agent-workspace--compose-text-lines window) agent-workspace-compose-max-lines half))))

(defun agent-workspace--compose-fit (window)
  "WINDOW, the compose line's, sized to show its text.

WINDOW, the compose line's, sized to show its text
\(`agent-workspace--compose-lines'): its rows taken from the feed above it,
or given back.  A feed following its end still shows its last line; all the
text fitting, it's shown from its start."
  (when-let* ((feed (window-prev-sibling window))
              ((window-parameter feed 'agent-workspace-room)))
    (let* ((line (window-default-line-height window))
           (want (- (* (agent-workspace--compose-lines window) line) (window-body-height window t)))
           ;; Never more than the feed can give.
           (spare (- (window-pixel-height feed) (window-min-size feed nil nil t)))
           (delta
            ;; Its header line and a line of text at least, not
            ;; `window-min-height''s 4 rows: bound from its buffer, which has
            ;; no value of its own (a bar's would be bound instead), not set
            ;; there (a layout with a popup open then failed to delete
            ;; windows). To the pixel: in whole lines, a window divider
            ;; (1 px) made its least 3 lines, and a line of text in
            ;; 3 never gave back the rest (refused: "No resizable window
            ;; below this one", the layout stopped half done).
            (with-current-buffer (window-buffer window)
              (let ((window-min-height 2)
                    (window-resize-pixelwise t))
                ;; Nor less than it can keep.
                (max (min want spare) (- (window-min-size window nil nil t) (window-pixel-height window)))))))
      (unless (zerop delta)
        (let ((following (with-current-buffer (window-buffer feed)
                           (and (derived-mode-p 'agent-workspace-room-mode)
                                (agent-workspace--room-last-line-p (window-point feed))))))
          (with-current-buffer (window-buffer window)
            (let ((window-min-height 2)
                  (window-resize-pixelwise t))
              (adjust-window-trailing-edge feed (- delta) nil t)))
          (when following
            (with-selected-window feed (recenter -1)))))
      (when (<= (agent-workspace--compose-text-lines window) (/ (window-body-height window t) line))
        (set-window-start window (with-current-buffer (window-buffer window) (point-min)) t)))))

(defun agent-workspace--compose-fit-own (window)
  "WINDOW, the compose line's, sized to its text:
the app's own change, not a border dragged
\(`agent-workspace--resize-own')."
  (agent-workspace--resize-own (window-frame window)
                               (lambda () (agent-workspace--compose-fit window))))

(defun agent-workspace--compose-resized-h (frame)
  "FRAME's compose line, its width changed (the frame resized, the room moved):
sized to its text again, unless the app's laid out again (that does it).
After `agent-workspace--resized-h' in `window-size-change-functions'."
  (dolist (window (window-list frame 'nomini))
    (when (and (eq (buffer-local-value 'major-mode (window-buffer window)) 'agent-workspace-compose-mode)
               (/= (window-pixel-width window) (window-pixel-width-before-size-change window)))
      (agent-workspace--compose-fit-own window))))


;; ====== ITS COMMANDS ======

(declare-function agent-workspace--reader-show "agent-workspace-reader")
(declare-function agent-workspace--issues-data "agent-workspace-handover")

(defun agent-workspace-room-compose (&optional to)
  "The cursor in the Activity panel's compose line (TO: \"#NAME \" in it).
The panel opened on the stage if its compose line isn't shown; full
size if the stage has no room for it (a frame too low)."
  (interactive)
  (let ((app (agent-workspace--here-or-error)))
    (select-window (or (agent-workspace--activity-pane-bring app)
                       (user-error "No room for the compose line in this frame")))
    (when (and to (= (point-min) (point-max)))
      (insert "#" to " "))
    (goto-char (point-max))
    (when (fboundp 'evil-insert-state) (evil-insert-state))))

(defun agent-workspace-talk ()
  "Talk to the agent here, in the Activity panel (#NAME in its compose line).
It's selected, the panel staying open.  On the panel's bar, its compose
line as it is."
  (interactive)
  (if agent-workspace--activity-pane-of
      (agent-workspace-room-compose)
    (let ((agent (agent-workspace--current)))
      (agent-workspace-room-compose (agent-workspace-agent-name agent))
      (agent-workspace--select-in-panel agent))))

(defun agent-workspace--room-issue-id (project entry)
  "The issue ENTRY, a line of PROJECT's room, is about: its id, or nil.
Its :issue-id (what an agent did to it, a ready one offered) or :issue
\(a message's); else one of the crew's issues as last fetched its text
names, the longest id first: \"claimed proj-7\", a loop's \"took
proj-7.2: Fix it\" (proj-7.2, not proj-7)."
  (or (plist-get entry :issue-id)
      (plist-get entry :issue)
      (when-let* ((text (plist-get entry :text))
                  ((fboundp 'agent-workspace--issues-data))
                  (data (agent-workspace--issues-data project))
                  (ids (seq-filter #'stringp (mapcar (lambda (issue) (plist-get issue :id))
                                                     (append (plist-get data :issues) (plist-get data :ready))))))
        (seq-find (lambda (id)
                    (string-match-p (concat "\\(?:\\`\\|[^[:alnum:]_.-]\\)" (regexp-quote id)
                                            "\\(?:\\'\\|[^[:alnum:]_.-]\\|\\.\\(?:\\'\\|[^[:alnum:]]\\)\\)")
                                    text))
                  (seq-sort-by #'length #'> (delete-dups ids))))))

(defun agent-workspace-room-open ()
  "RET on a line of the feed: its issue read, or its agent's pane open.
An issue's line (what an agent did to it, a ready one offered,
`agent-workspace-room-kinds'): the issue read, where RET in the issue
list reads one.  Another's (an answer, a hand), its agent's pane open,
the stage again if the panel was full size; its agent gone from the crew,
its long text unfolded, or folded, as TAB does."
  (interactive)
  (when-let* ((entry (get-text-property (point) 'agent-workspace-entry)))
    (let ((project agent-workspace--room-project))
      (if-let* (((eq (agent-workspace-room-group entry) 'issue))
                (id (agent-workspace--room-issue-id project entry)))
          (agent-workspace--reader-show project id t)
        (if-let* ((agent (agent-workspace-agent (or (plist-get entry :agent) (plist-get entry :to)) project)))
            (progn
              (when-let* ((app (agent-workspace--app project))
                          ((eq (agent-workspace--app-view app) 'activity)))
                (setf (agent-workspace--app-view app) 'stage))
              (agent-workspace-select agent t))
          (when (agent-workspace--room-foldable-p entry)
            (agent-workspace--room-fold-text entry)))))))

(defun agent-workspace--room-fold-text (entry)
  "ENTRY's long text, here in the feed, shown whole, or folded again.
The cursor on its first line."
  (setq agent-workspace--room-unfolded
        (if (memq entry agent-workspace--room-unfolded)
            (remq entry agent-workspace--room-unfolded)
          ;; Those dropped from the feed since, forgotten.
          (cons entry (seq-filter (lambda (other) (memq other agent-workspace--room-entries))
                                  agent-workspace--room-unfolded))))
  (agent-workspace--room-redraw agent-workspace--room-project)
  (goto-char (point-min))
  (when-let* ((match (text-property-search-forward 'agent-workspace-entry entry #'eq)))
    (goto-char (prop-match-beginning match))))

(defun agent-workspace-room-fold ()
  "TAB: the thread of the line here folded to its first line, or unfolded.
On a line with a long text folded (a one-job agent's result), that text
shown whole, or folded again.  On another, the Activity panel folded (its
bar)."
  (interactive)
  (let* ((entry (get-text-property (line-beginning-position) 'agent-workspace-entry))
         (thread (plist-get entry :thread)))
    (cond
     (thread
        (setq agent-workspace--room-folded
              (if (member thread agent-workspace--room-folded)
                  (delete thread agent-workspace--room-folded)
                (cons thread agent-workspace--room-folded)))
        (agent-workspace--room-redraw agent-workspace--room-project)
        (goto-char (point-min))
        (when-let* ((match (text-property-search-forward
                            'agent-workspace-entry thread
                            (lambda (thread entry) (equal (plist-get entry :thread) thread)))))
          (goto-char (prop-match-beginning match))))
     ((agent-workspace--room-foldable-p entry) (agent-workspace--room-fold-text entry))
     (t (agent-workspace--activity-pane-toggle (agent-workspace--here-or-error))))))

(defun agent-workspace--room-filters (project)
  "The feed's filters, as F offers them: ((WORDS . FILTER)...).
All, talk, activity, the groups of the crew's activity, then each agent
of PROJECT's crew: (\"ada's\" . \"ada\"); then those that left it, their
lines still in the feed, the latest first: (\"ivy's (left)\" . \"ivy\")."
  (append '(("all" . nil)
            ("talk: yours and the agents' answers" . talk)
            ("activity: what the crew does" . activity)
            ("hands" . hand) ("issues" . issue) ("messages" . message) ("monitors" . monitor))
          (mapcar (lambda (agent)
                    (let ((name (agent-workspace-agent-name agent)))
                      (cons (concat name "'s") name)))
                  (agent-workspace--ordered project))
          (mapcar (lambda (name) (cons (concat name "'s (left)") name))
                  (seq-uniq (seq-keep (lambda (entry)
                                        (and (eq (plist-get entry :kind) 'left)
                                             (not (agent-workspace-agent (plist-get entry :agent) project))
                                             (plist-get entry :agent)))
                                      (reverse agent-workspace--room-entries))))))

(defun agent-workspace-room-filter (&optional filter)
  "The feed filtered to FILTER (F: picked from its filters).
All of it; talk only, yours and the agents' answers; activity only, what
the crew does; hands, issues, messages or monitors only (their groups,
`agent-workspace-room-kinds'); an agent's, its lines and those to it.
FILTER as `agent-workspace--room-filter' has it: nil, `talk',
`activity', `hand', `issue', `message', `monitor' or an agent's name."
  (interactive (let* ((filters (agent-workspace--room-filters agent-workspace--room-project))
                      (words (completing-read
                              (format "Show (now %s): " (agent-workspace--room-filter-text agent-workspace--room-filter))
                              (mapcar #'car filters) nil t)))
                 (list (cdr (assoc words filters)))))
  (setq agent-workspace--room-filter filter)
  (agent-workspace--room-redraw agent-workspace--room-project)
  (agent-workspace--room-header-stale agent-workspace--room-project))

(defun agent-workspace-view-stage ()
  "The stage in place of what's there (1).
The Activity panel full size (open on the stage then), the branches, an
issue read there."
  (interactive)
  (let ((app (agent-workspace--here-or-error)))
    (setf (agent-workspace--app-view app) 'stage)
    (agent-workspace-layout app)))

;; ====== ITS WINDOWS ======

(defun agent-workspace--room-show (window project)
  "PROJECT's room in WINDOW: its feed, its compose line below it.
The compose line in a window split off WINDOW, as high as its text
\(`agent-workspace--compose-fit'): that window, or nil if WINDOW is too
low for both.  Each its own header line (its Activity panel's line, the
compose line's hints), no mode line; the feed drawn."
  (let* ((window-min-height 2)
         (compose (condition-case nil (split-window window -3 'below) (error nil))))
    (dolist (each (delq nil (list window compose)))
      (set-window-dedicated-p each nil)
      (dolist (parameter '(mode-line-format tab-line-format))
        (set-window-parameter each parameter 'none))
      ;; Its buffer's own header line, not what the window had (an
      ;; agent's open pane's, the stage's).
      (dolist (parameter '(header-line-format agent-workspace-side agent-workspace-pane agent-workspace-bar))
        (set-window-parameter each parameter nil))
      (set-window-parameter each 'agent-workspace-room t)
      (set-window-display-table each nil)
      ;; The frame's fringes and margins, not a bar's none.
      (set-window-fringes each nil nil)
      (set-window-margins each nil nil))
    ;; Drawn below, once, where its cursor was.
    (set-window-buffer window (agent-workspace--room-feed project))
    (agent-workspace--compose-prompt-draw project)
    (when compose
      (set-window-buffer compose (agent-workspace--compose-buffer project))
      ;; Its height, its text's (a line at least), from the feed.
      (agent-workspace--compose-fit compose))
    (agent-workspace--room-redraw project)
    compose))

(provide 'agent-workspace-room)

;;; agent-workspace-room.el ends here
