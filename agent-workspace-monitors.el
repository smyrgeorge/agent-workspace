;;; agent-workspace-monitors.el --- Monitors: rules that act on the crew  -*- lexical-binding: t; -*-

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

;; Monitors: what you keep doing by hand to the crew, written down once,
;; done by the crew itself, on a schedule or when something happens in it,
;; each time said with whether it helped.
;;
;; PROJECT/.agent-workspace/monitors/NAME.el, committed with the project,
;; holds one form:
;;
;;   (agent-workspace-monitor
;;    :version 1
;;    :when (:stalled 20)
;;    :do (:send "You've shown no progress for 20 minutes: say why.")
;;    :tries 3 :cooldown 15
;;    :then (:tell-user))
;;
;; :when, a schedule: (:every MINUTES), (:daily "HH:MM"); or a crew event,
;; for each agent it happens to: (:stalled MINUTES), the pulse's stall
;; (stalls.el) with MINUTES its set time; (:hand MINUTES), its hand raised
;; that long; (:stuck).  :do: (:send TEXT :to NAME|#ROLE), sent as the
;; room sends it, to the event's agent without :to (an agent other than
;; the event's gets who and what it's about under TEXT); (:workflow NAME
;; :issue ID|it :input (:NAME VALUE...)), an agent workflow's run started,
;; not waited for (agent-workflow, when it's there; `it', the event's
;; agent's issue); (:tell-user TEXT); or a function of the monitor and the
;; event, (lambda (monitor event) ...), whose plist says what it did: :did
;; its words, :quiet nothing said in the room.
;;
;; An event is tried at most :tries times (1), :cooldown minutes (15)
;; apart, for as long as it lasts; after the last, :then (:tell-user) tells
;; you, once (`agent-workspace-monitor-tell-functions', else the echo
;; area).  A schedule fires each time it comes, from when its crew opened
;; (:every) or at its time of day, not after it if Emacs wasn't running.
;;
;; Read as its crew opens (its first agent in this Emacs) and again as the
;; folder changes: read only, never evaluated, its :do's function evaluated
;; once it may run.  It runs once you trust it, as Agent UI's dashboards
;; do: its project trusted, or its file as it is (its content's sha256) in
;; Agent UI's trust file (M-x agent-workspace-trust-monitor).  Until then,
;; it's said in the room, once.  A file calling what waits, Emacs frozen
;; meanwhile (`agent-ui-dashboard-blocking'), is refused, as is one that's
;; wrong; `agent-workspace-monitor-run' runs a command without waiting.
;;
;; Each firing is said in the room (a function's that returned :quiet
;; isn't, nor its outcome) and written in the crew's log (log.el) with its
;; outcome: for an agent, whether it moved within the cooldown (a
;; tool call, its state changed, a commit: stalls.el's progress); else
;; what its action did.  Paused (M-x agent-workspace-monitor-pause), it
;; fires nothing, and crew.json keeps it paused (saved.el) after a
;; restart.  Each change of a monitor's status goes to
;; `agent-workspace-monitor-functions'; `agent-workspace-monitors' gives
;; them all, as bin/agent-workspace monitors prints them.
;;
;; :when also: (:issue-closed ID), the issue closed (bd show, each
;; minute); (:agent-rest NAME), the agent at the desk, done or napping;
;; (:idle MINUTES :agents (NAME #ROLE...)), an agent at the desk or done
;; MINUTES since its session's last turn ended (napping costs nothing),
;; those :agents names alone if it says; (:leftover MINUTES), a looping
;; agent holding no issue, waiting on its own background work MINUTES
;; since that wait began (it's given no issue meanwhile), the event
;; lasting until it rests, its loop is off or it holds an issue: the turn
;; a try starts doesn't end it, its next try once it has waited MINUTES
;; again; (:check COMMAND :every MINUTES), COMMAND run each MINUTES (5),
;; not waited for, firing once it exits 0.
;; :do also: (:restart), the event's agent started again, fresh, as r
;; does, said in the room with why ("ada started again, fresh: 10m idle");
;; an idle one not while anything would be lost (its hand raised, its
;; turn started since, an event or a prompt queued for it, its background
;; work, text typed at its prompt): it waits for its next rest.
;;
;; Starters: starters/monitors/NAME.eld, shipped with the package
;; (`agent-workspace-starter-monitors-directory'), every crew's, run
;; without asking for trust: stuck-on-issue (a stalled agent reported to the
;; lead), idle-too-long (the lead and the scribe started again, fresh,
;; after 10 minutes at rest) and stuck-on-leftover (a looping agent asked
;; to stop what it left running, which keeps it from being given its
;; next issue).  Monitors are read from the starters, then the project's
;; folder, then your local one
;; (PROJECT/.agent-shell/agent-workspace/monitors/, out of git), a file
;; acting on the one of its name before it, the last deciding: a whole
;; monitor replaces it; (:extends t ...) changes only the keys it gives;
;; (:off t) turns it off (its status off, with the file that did).  The
;; files whose code it runs (the last that replaced it whole, those after
;; that changed it) are each trusted, a starter's always.  Its status
;; says where it comes from: :origin, :layers, :origin-text ("starter,
;; :when changed by project").  Each open crew watches the project's
;; folder, your local one and the starters', and their files: one added,
;; changed or removed, its monitors are read again.  The starters' folder
;; gone (the package being rebuilt), an open crew keeps its starters as
;; they were, and reads them again once the folder is back.
;;
;; Temporary monitors: PROJECT/.agent-shell/agent-workspace/monitors/NAME.el
;; with how it ends (:once, :until) or who made it (:made-by, :made): any
;; other file there is yours.  Made by bin/agent-workspace monitor add
;; (`agent-workspace-monitor-add'), for an agent or a script waiting for
;; something without a loop of its own.  Read as the others, with how it
;; ends: :once t, after it fires once; :until TIME, at TIME (ISO 8601,
;; absolute: it goes on after a restart until then).  Then its file is
;; deleted, said in the room.  :made-by, the agent that made it (none: the
;; shell).  It only sends: its :do (:send TEXT :to NAME) or (:tell-user
;; TEXT), anything else refused; an agent's goes as that agent's message
;; (the crew's talk switch applies) to another agent.  The file the command
;; writes is trusted as it's written: one written otherwise waits for
;; yours, as the project's do.
;;
;; Nothing ticks: a timer for the next thing that can happen (a schedule
;; due, an agent becoming stalled, a hand raised long enough, a wait long
;; enough, a try's cooldown over, a check due, a temporary monitor's end),
;; and a look after any agent's state changes.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'filenotify)
(require 'parse-time)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-log)
(require 'agent-workspace-stalls)

;; Agent UI's dashboards' (agent-ui-dashboards.el), loaded with its parts.
(defvar agent-ui-dashboard-blocking)
(declare-function agent-workspace--hold-keeps-p "agent-workspace-holds")
(declare-function agent-workspace--look-until "agent-workspace-holds")
(declare-function agent-ui-dashboard-trusted-p "agent-ui-dashboards" (file &optional hash))
(declare-function agent-ui-dashboard-trust "agent-ui-dashboards" (file &optional hash))
(declare-function agent-ui-trust-project "agent-ui-trust" (root))

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--bd-command "agent-workspace-issues")
(declare-function agent-workspace--recipients "agent-workspace-room")
(declare-function agent-workspace-room-post "agent-workspace-room")
(declare-function agent-workspace-send "agent-workspace-session")
(declare-function agent-workspace--crew-save-soon "agent-workspace-saved")
(declare-function agent-workspace-crew-read "agent-workspace-saved")
(declare-function agent-workspace--pulse-duration "agent-workspace-pulse")
(declare-function agent-workspace-message-send "agent-workspace-messages")
(declare-function agent-workspace--inbox-for "agent-workspace-inbox")
(declare-function agent-workspace--inbox-waiting "agent-workspace-inbox")
(declare-function agent-workspace--queued-p "agent-workspace-free")
(declare-function agent-workspace--typed-p "agent-workspace-free")
(declare-function agent-workspace-loop-p "agent-workspace-coordinator-dispatch")
(declare-function agent-workspace--background-p "agent-workspace-background")
(declare-function agent-workspace--background-since "agent-workspace-background")
(declare-function agent-workspace--background-words "agent-workspace-background")
(declare-function agent-workspace-paused-p "agent-workspace-pause")

;; agent-workflow's, used when it's there.
(declare-function agent-workflow-run "ext:agent-workflow")
(declare-function agent-workflow-run-ticket "ext:agent-workflow")
(declare-function agent-workflow-run-name "ext:agent-workflow")

;; ====== VARIABLES ======

(defconst agent-workspace-monitor-version 1
  "The monitor files this agent workspace reads: their :version.")

(defconst agent-workspace--monitors-directory ".agent-workspace/monitors/"
  "Where a project's monitors are, in its root.")

(defconst agent-workspace--monitors-local-directory ".agent-shell/agent-workspace/monitors/"
  "Where a project's temporary monitors are, in its root: local, out of git.")

(defvar agent-workspace-starter-monitors-directory
  (expand-file-name "starters/monitors/" agent-workspace--directory)
  "The starter monitors, shipped with the package: NAME.eld each.
Every crew has them, but those a file of the same name in its project's
or your local folder replaces, changes or turns off.  nil: none.")

(defconst agent-workspace--monitor-keys '(:version :when :do :tries :cooldown :then)
  "What a monitor's form has.")

(defconst agent-workspace--monitor-layer-keys '(:extends :off)
  "What a file of a monitor's name has besides, for the one before it.
:extends t, only the keys it gives changed; :off t, it turned off.")

(defconst agent-workspace--monitor-temporary-keys '(:once :until :made-by :made)
  "What a temporary monitor's form has besides: how it ends, who made it.")

(defconst agent-workspace--monitor-check-minutes 5
  "A check's minutes between its runs, unless its :every says.")

(defconst agent-workspace--monitor-issue-minutes 1
  "The minutes between looks at an issue's status, for (:issue-closed ID).")

(defconst agent-workspace--monitor-rest '(desk done nap)
  "The states an agent is at rest in, for (:agent-rest NAME).")

(defconst agent-workspace--monitor-idle '(desk done)
  "The states an agent is idle in, for (:idle MINUTES): napping costs nothing.")

(defconst agent-workspace--monitor-cooldown 15
  "A monitor's minutes between tries, and for its agent to move.
Unless its :cooldown says.")

(defconst agent-workspace--monitor-run-timeout 60
  "The seconds a monitor's command runs before it's killed, unless it says.")

(defvar agent-workspace-monitor-functions nil
  "Called with a project and a monitor's status, each time it changes.

Called with a project (its root) and a monitor's status (a plist, as
`agent-workspace-monitors' gives it) each time it changes: read, read
again, its last firing found in the crew's log (read after it), removed
\(its :status `removed'), on, paused, not trusted, refused, fired, its
firing's outcome known, you told.")

(defvar agent-workspace-monitor-tell-functions nil
  "Called with a project, a text and a monitor's status, to tell you.

Called with a project (its root), a text (\"Monitor stuck-on-issue: linus is
still stalled after 3 tries\") and the monitor's status (a plist), until
one returns non-nil: told.  None does: said in the echo area.  A
monitor's (:tell-user), and its :then (:tell-user) after its last try.")

(defvar agent-workspace--monitors (make-hash-table :test #'equal)
  "Each crew's monitors, while it's open: its project's root to a plist.

Each crew's monitors, while it's open: its project's root to a plist.
:monitors, each a plist (`agent-workspace--monitor-build', then what it
does); :timer, its next look; :soon, a look in a moment; :reread, its
folder read again in a moment; :watches, file-notify's ((DESCRIPTOR .
FILE)...); :starters, the starters' files as last read, kept while their
folder is gone; :processes, its commands running.")

(defvar agent-workspace--monitors-paused (make-hash-table :test #'equal)
  "Each project's paused monitors, their names (crew.json's), read once.")

(defvar agent-workspace--monitor-hands (make-hash-table :test #'eq :weakness 'key)
  "When each agent raised its hand, a `float-time'; lowered, forgotten.")

(defvar agent-workspace--monitors-said (make-hash-table :test #'equal)
  "What the room was told of each project's monitors not run.
A project's root to ((NAME STATUS HASH)...): not said again until one
changes.")

;; ====== THE FORM ======

(defmacro agent-workspace-monitor (&rest props)
  "A monitor, its file's one form (see the top of this file).
PROPS as they are, data, not evaluated: but its :do when it's a function,
\(lambda (monitor event) ...) or #\\='NAME."
  (cl-loop for (key _) on props by #'cddr
           unless (memq key '(:version :when :do :tries :cooldown :then :extends :off :once :until :made-by :made))
           do (error "Agent workspace: agent-workspace-monitor has %S: it has %s" key
                     "version, when, do, tries, cooldown, then, extends, off, once, until, made-by, made"))
  `(list ,@(cl-loop for (key value) on props by #'cddr
                    append (list key (if (and (eq key :do)
                                              (or (eq (car-safe value) 'lambda) (eq (car-safe value) 'function)))
                                         value
                                       (list 'quote value))))))

;; ====== READING ONE ======

(defun agent-workspace--monitors-folder (project)
  "PROJECT's monitors' folder."
  (expand-file-name agent-workspace--monitors-directory (agent-workspace--root project)))

(defun agent-workspace--monitors-local-folder (project)
  "PROJECT's temporary monitors' folder: local, out of git."
  (expand-file-name agent-workspace--monitors-local-directory (agent-workspace--root project)))

(defun agent-workspace--monitor-folder-files (folder &optional extension)
  "FOLDER's monitors' files, by their names: NAME.el, or NAME.EXTENSION.
FOLDER nil or not there: none.  A link to a file gone is left out: a
package manager's, to a starter removed from the package's checkout."
  (and folder (file-directory-p folder)
       (sort (seq-filter #'file-exists-p
                         (directory-files folder t (format "\\`[^.#].*\\.%s\\'" (or extension "el"))))
             #'string<)))

(defun agent-workspace--monitor-starter-files ()
  "The starter monitors' files, by their names; none without their folder."
  (agent-workspace--monitor-folder-files agent-workspace-starter-monitors-directory "eld"))

(defun agent-workspace--monitor-files (project)
  "PROJECT's monitors' files in its folders, by their names.
Its own, then your local ones (temporary ones among them); not the
starters, the package's."
  (append (agent-workspace--monitor-folder-files (agent-workspace--monitors-folder project))
          (agent-workspace--monitor-folder-files (agent-workspace--monitors-local-folder project))))

(defun agent-workspace--monitor-local-file-p (file)
  "Non-nil if FILE is in its project's local monitors' folder.
Yours, or a temporary one's."
  (string-suffix-p agent-workspace--monitors-local-directory (file-name-directory file)))

(defun agent-workspace--monitor-origin (file)
  "Where FILE, a monitor's, comes from: starter, project or local."
  (cond ((and agent-workspace-starter-monitors-directory
              (file-in-directory-p file agent-workspace-starter-monitors-directory))
         'starter)
        ((agent-workspace--monitor-local-file-p file) 'local)
        (t 'project)))

(defun agent-workspace--monitor-place (origin name)
  "Where the file of the monitor NAME from ORIGIN is, in words.
\"the starter\", \".agent-workspace/monitors/stuck-on-issue.el\",
\".agent-shell/agent-workspace/monitors/stuck-on-issue.el\"."
  (pcase origin
    ('starter "the starter")
    ('local (concat agent-workspace--monitors-local-directory name ".el"))
    (_ (concat agent-workspace--monitors-directory name ".el"))))

(defun agent-workspace--monitor-wrong (format &rest args)
  "A user error saying what's wrong with a monitor: FORMAT with ARGS."
  (user-error "%s" (apply #'format format args)))

(defun agent-workspace--monitor-show (value)
  "VALUE as a monitor's problem shows it: printed, cut to 60 characters."
  (truncate-string-to-width (format "%S" value) 60 nil nil "…"))

(defun agent-workspace--monitor-forms (text)
  "TEXT's top-level forms (a monitor file's), read, never evaluated.
A user error saying where it doesn't read."
  (with-temp-buffer
    (insert text)
    (goto-char (point-min))
    (let ((forms nil)
          (failed nil))
      (condition-case err
          (with-syntax-table emacs-lisp-mode-syntax-table
            (while (progn (forward-comment (buffer-size)) (not (eobp)))
              (push (read (current-buffer)) forms)))
        (end-of-file (setq failed "its file ends inside a form (a parenthesis or a quote missing?)"))
        (error (setq failed (format "its file doesn't read, at line %d: %s"
                                    (line-number-at-pos) (error-message-string err)))))
      (when failed (agent-workspace--monitor-wrong "%s" failed))
      (nreverse forms))))

(defun agent-workspace--monitor-keys-problem (keys allowed what)
  "What's wrong with KEYS, WHAT's keys and their values, or nil.
ALLOWED: the keys it takes."
  (cond ((not (and (proper-list-p keys) (cl-evenp (length keys))))
         (format "%s takes keys and their values" what))
        ((cl-loop for (key _) on keys by #'cddr
                  unless (memq key allowed)
                  return (format "%s has %s: it has %s" what (agent-workspace--monitor-show key)
                                 (mapconcat #'symbol-name allowed ", "))))))

(defun agent-workspace--monitor-schedule-p (when)
  "Non-nil if WHEN, a monitor's :when, is a schedule: (:every ...), (:daily ...)."
  (memq (car-safe when) '(:every :daily)))

(defun agent-workspace--monitor-checked-p (when)
  "Non-nil if WHEN, a monitor's :when, is learnt by running a command.
\(:check ...), (:issue-closed ...): their event is no agent's."
  (memq (car-safe when) '(:check :issue-closed)))

(defun agent-workspace--monitor-minutes-p (value &optional zero)
  "Non-nil if VALUE is minutes: a number above 0 (ZERO: or 0)."
  (and (numberp value) (if zero (>= value 0) (> value 0))))

(defun agent-workspace--monitor-time-of-day (at)
  "AT, \"HH:MM\", as (HOURS . MINUTES), or nil if it isn't a time of day."
  (when (and (stringp at) (string-match "\\`\\([01]?[0-9]\\|2[0-3]\\):\\([0-5][0-9]\\)\\'" at))
    (cons (string-to-number (match-string 1 at)) (string-to-number (match-string 2 at)))))

(defun agent-workspace--monitor-when-problem (when)
  "What's wrong with WHEN, a monitor's :when, or nil."
  (pcase when
    (`(:every ,n) (unless (agent-workspace--monitor-minutes-p n)
                    (format "(:every MINUTES) takes minutes above 0, not %s" (agent-workspace--monitor-show n))))
    (`(:daily ,at) (unless (agent-workspace--monitor-time-of-day at)
                     (format "(:daily \"HH:MM\") takes a time of day, \"09:00\", not %s"
                             (agent-workspace--monitor-show at))))
    (`(:stalled ,n) (unless (agent-workspace--monitor-minutes-p n)
                      (format "(:stalled MINUTES) takes minutes above 0, not %s" (agent-workspace--monitor-show n))))
    (`(:hand ,n) (unless (agent-workspace--monitor-minutes-p n t)
                   (format "(:hand MINUTES) takes minutes, 0 or more, not %s" (agent-workspace--monitor-show n))))
    (`(:stuck) nil)
    (`(:issue-closed ,id) (unless (and (stringp id) (string-match-p "\\`[A-Za-z0-9._-]+\\'" id))
                            (format "(:issue-closed ID) takes an issue's id, not %s" (agent-workspace--monitor-show id))))
    (`(:agent-rest ,name) (unless (and (stringp name) (string-match-p "\\`[a-z][a-z0-9-]*\\'" name))
                            (format "(:agent-rest NAME) takes an agent's name, not %s"
                                    (agent-workspace--monitor-show name))))
    (`(:idle ,n . ,keys)
     (cond ((not (agent-workspace--monitor-minutes-p n))
            (format "(:idle MINUTES) takes minutes above 0, not %s" (agent-workspace--monitor-show n)))
           ((agent-workspace--monitor-keys-problem keys '(:agents) "(:idle MINUTES ...)"))
           ((let ((agents (plist-get keys :agents))
                  (case-fold-search nil))
              (when (and (plist-member keys :agents)
                         (not (and agents (proper-list-p agents)
                                   (seq-every-p (lambda (name)
                                                  (and (stringp name) (string-match-p "\\`#?[a-z][a-z0-9-]*\\'" name)))
                                                agents))))
                (format "(:idle MINUTES :agents (\"ada\" \"#lead\")) takes agents' names and #ROLEs, not %s"
                        (agent-workspace--monitor-show agents)))))))
    (`(:leftover ,n) (unless (agent-workspace--monitor-minutes-p n)
                       (format "(:leftover MINUTES) takes minutes above 0, not %s" (agent-workspace--monitor-show n))))
    (`(:check ,command . ,keys)
     (cond ((not (or (and (stringp command) (not (string-blank-p command)))
                     (and command (proper-list-p command) (seq-every-p #'stringp command))))
            (format "(:check COMMAND) takes a command, a string for the shell or a list, not %s"
                    (agent-workspace--monitor-show command)))
           ((agent-workspace--monitor-keys-problem keys '(:every) "(:check COMMAND ...)"))
           ((and (plist-member keys :every) (not (agent-workspace--monitor-minutes-p (plist-get keys :every))))
            (format "(:check COMMAND :every MINUTES) takes minutes above 0, not %s"
                    (agent-workspace--monitor-show (plist-get keys :every))))))
    (_ (format "its :when is (:every MINUTES), (:daily \"HH:MM\"), (:stalled MINUTES), (:hand MINUTES), (:stuck), (:issue-closed ID), (:agent-rest NAME), (:idle MINUTES), (:leftover MINUTES) or (:check COMMAND :every MINUTES), not %s"
               (agent-workspace--monitor-show when)))))

(defun agent-workspace--monitor-code-p (do)
  "Non-nil if DO, a monitor's :do, is a function: (lambda ...), #\\='NAME."
  (or (eq (car-safe do) 'lambda) (eq (car-safe do) 'function)))

(defun agent-workspace--monitor-do-problem (do schedule)
  "What's wrong with DO, a monitor's :do, or nil.
SCHEDULE: its :when is no agent's event, a string naming it (\"a
schedule\", \"a check\")."
  (pcase do
    ((pred agent-workspace--monitor-code-p) nil)
    (`(:send . ,rest)
     (let ((text (car-safe rest))
           (to (plist-get (cdr-safe rest) :to)))
       (cond ((not (and (stringp text) (not (string-empty-p (string-trim text)))))
              "(:send TEXT) takes the text to send first")
             ((agent-workspace--monitor-keys-problem (cdr rest) '(:to) "(:send TEXT ...)"))
             ((and to (not (and (stringp to) (string-match-p "\\`#?[a-z][a-z0-9-]*\\'" to))))
              (format "(:send TEXT :to NAME) takes an agent's name, #ROLE or #all, not %s"
                      (agent-workspace--monitor-show to)))
             ((and schedule (not to))
              (format "%s is no agent's event: (:send TEXT :to NAME), or :to \"#ROLE\"" schedule)))))
    (`(:workflow . ,rest)
     (let ((name (car-safe rest))
           (keys (cdr-safe rest)))
       (cond ((not (and (stringp name) (string-match-p "\\`[A-Za-z0-9._-]+\\'" name)))
              "(:workflow NAME) takes the workflow's name first")
             ((agent-workspace--monitor-keys-problem keys '(:issue :input) "(:workflow NAME ...)"))
             ((not (or (null (plist-get keys :issue)) (eq (plist-get keys :issue) 'it)
                       (and (stringp (plist-get keys :issue)) (not (string-empty-p (plist-get keys :issue))))))
              (format "(:workflow NAME :issue ID) takes an issue's id, or it, not %s"
                      (agent-workspace--monitor-show (plist-get keys :issue))))
             ((and schedule (eq (plist-get keys :issue) 'it))
              (format "%s is no agent's event: :issue it has no issue to name" schedule))
             ((let ((input (plist-get keys :input)))
                (unless (and (proper-list-p input) (cl-evenp (length input))
                             (cl-loop for (key value) on input by #'cddr
                                      always (and (keywordp key) (or (stringp value) (numberp value)))))
                  "(:workflow NAME :input (:NAME VALUE...)) takes inputs' names and their values"))))))
    (`(:tell-user . ,rest)
     (unless (or (null rest) (and (stringp (car rest)) (null (cdr rest))))
       "(:tell-user TEXT) takes a text, or nothing"))
    (`(:restart . ,rest)
     (cond (rest (format "(:restart) takes nothing, not %s" (agent-workspace--monitor-show rest)))
           (schedule (format "%s is no agent's event: (:restart) has no agent to start again" schedule))))
    (_ (format "its :do is (:send TEXT), (:workflow NAME), (:restart), (:tell-user) or (lambda (monitor event) ...), not %s"
               (agent-workspace--monitor-show do)))))

(defun agent-workspace--monitor-then-problem (then)
  "What's wrong with THEN, a monitor's :then, or nil."
  (unless (or (null then)
              (equal then '(:tell-user))
              (and (eq (car-safe then) :tell-user) (stringp (car-safe (cdr then))) (null (cddr then))))
    (format "its :then is (:tell-user) or (:tell-user TEXT), not %s" (agent-workspace--monitor-show then))))

(defun agent-workspace--monitor-blocking (text)
  "The calls that wait in TEXT, a monitor's file's.
Outside its comments and strings: Agent UI's (`agent-ui-dashboard-blocking'),
and `accept-process-output' with no timeout.  \"line N: NAME waits...\"
each."
  (with-temp-buffer
    (insert text)
    (with-syntax-table emacs-lisp-mode-syntax-table
      (let ((re (concat "\\(?:(\\|#'\\)\\("
                        (regexp-opt (mapcar #'symbol-name (cons 'accept-process-output agent-ui-dashboard-blocking)))
                        "\\)\\_>"))
            (found nil))
        (goto-char (point-min))
        (while (re-search-forward re nil t)
          (let ((start (match-beginning 0))
                (call (match-string 1)))
            (unless (or (nth 8 (save-excursion (syntax-ppss start)))
                        ;; With a timeout, it returns.
                        (and (equal call "accept-process-output")
                             (eq (char-after start) ?\()
                             (let ((n (proper-list-p (condition-case nil
                                                         (save-excursion (goto-char start) (read (current-buffer)))
                                                       ((end-of-file invalid-read-syntax) nil)))))
                               (and n (>= n 3)))))
              (push (format "line %d: %s waits, Emacs frozen meanwhile: run a command with agent-workspace-monitor-run"
                            (line-number-at-pos start) call)
                    found))))
        (nreverse found)))))

(defun agent-workspace--monitor-plain (value)
  "VALUE, a monitor's data (checked), its strings without text properties.
A file's #(\"...\" ...) string: shown in the room, a property runs code."
  (cond ((stringp value) (substring-no-properties value))
        ((consp value) (cons (agent-workspace--monitor-plain (car value))
                             (agent-workspace--monitor-plain (cdr value))))
        (t value)))

(defun agent-workspace--monitor-time (text)
  "TEXT, a temporary monitor's :until or :made, as a `float-time', or nil.
ISO 8601, absolute: \"2026-12-19T18:30:00+0200\" (its offset left out:
here)."
  (when (and (stringp text) (string-match-p "\\`[0-9]\\{4\\}-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]" text))
    (condition-case nil
        (float-time (parse-iso8601-time-string text))
      (error nil))))

(defun agent-workspace--monitor-no-agent (when)
  "WHEN, a monitor's :when, named if it's no agent's event, else nil.
\"a schedule\", \"a check\", \"an issue closed\"."
  (cond ((agent-workspace--monitor-schedule-p when) "a schedule")
        ((eq (car-safe when) :check) "a check")
        ((eq (car-safe when) :issue-closed) "an issue closed")))

(defun agent-workspace--monitor-temporary-problem (props)
  "What's wrong with PROPS, a temporary monitor's form's, or nil.
It ends (:once t, :until TIME), it only sends, its maker a name."
  (let ((do (plist-get props :do))
        (made-by (plist-get props :made-by)))
    (cond ((not (memq (plist-get props :once) '(nil t)))
           (format "its :once is t or nil, not %s" (agent-workspace--monitor-show (plist-get props :once))))
          ((and (plist-get props :until) (not (agent-workspace--monitor-time (plist-get props :until))))
           (format "its :until is a time, \"2026-12-19T18:30:00+0200\", not %s"
                   (agent-workspace--monitor-show (plist-get props :until))))
          ((not (or (plist-get props :once) (plist-get props :until)))
           "a temporary monitor ends: :once t, :until \"2026-12-19T18:30:00+0200\", or both")
          ((not (memq (car-safe do) '(:send :tell-user)))
           (format "a temporary monitor only sends: its :do is (:send TEXT :to NAME) or (:tell-user TEXT), not %s"
                   (if (agent-workspace--monitor-code-p do) "a function" (agent-workspace--monitor-show do))))
          ((and made-by (not (and (stringp made-by) (string-match-p "\\`[a-z][a-z0-9-]*\\'" made-by))))
           (format "its :made-by is an agent's name, not %s" (agent-workspace--monitor-show made-by)))
          ((and (plist-get props :made) (not (agent-workspace--monitor-time (plist-get props :made))))
           (format "its :made is a time, not %s" (agent-workspace--monitor-show (plist-get props :made)))))))

(defun agent-workspace--monitor-form (text)
  "TEXT's one form, a monitor file's, read, never evaluated: its keys.
\(agent-workspace-monitor :when (:stuck) :do (:tell-user)) gives (:when
\(:stuck) :do (:tell-user)).  A user error if it's not one such form."
  (let* ((forms (agent-workspace--monitor-forms text))
         (form (car forms)))
    (unless (and (= (length forms) 1) (eq (car-safe form) 'agent-workspace-monitor))
      (agent-workspace--monitor-wrong "its file holds one form, (agent-workspace-monitor :when ... :do ...), not %s"
                                      (if (= (length forms) 1)
                                          (agent-workspace--monitor-show form)
                                        (format "%d forms" (length forms)))))
    (cdr form)))

(defun agent-workspace--monitor-temporary-props-p (props)
  "Non-nil if PROPS, a monitor's form's keys, have a temporary one's.
:once, :until, :made-by, :made: how it ends, who made it."
  (and (proper-list-p props)
       (seq-some (lambda (key) (plist-member props key)) agent-workspace--monitor-temporary-keys)))

(defun agent-workspace--monitor-props (props text temporary)
  "PROPS, the keys of TEXT's form (a monitor file's), checked as a file's.
Its keys a monitor's, and :extends or :off, or a TEMPORARY one's (none
of those two); its version; :off t alone; nothing in TEXT calling what
waits.  PROPS; a user error saying what's wrong."
  (when-let* (((not temporary))
              ((proper-list-p props))
              (key (seq-find (lambda (key) (plist-member props key)) agent-workspace--monitor-temporary-keys)))
    (agent-workspace--monitor-wrong "%s is a temporary monitor's, in %s" key
                                    agent-workspace--monitors-local-directory))
  (when-let* ((why (agent-workspace--monitor-keys-problem
                    props (append agent-workspace--monitor-keys
                                  (if temporary
                                      agent-workspace--monitor-temporary-keys
                                    agent-workspace--monitor-layer-keys))
                    "agent-workspace-monitor")))
    (agent-workspace--monitor-wrong "%s" why))
  (unless (memql (plist-get props :version) (list nil agent-workspace-monitor-version))
    (agent-workspace--monitor-wrong "it's version %s: this agent workspace reads version %d"
                                    (agent-workspace--monitor-show (plist-get props :version))
                                    agent-workspace-monitor-version))
  (dolist (key agent-workspace--monitor-layer-keys)
    (unless (memq (plist-get props key) '(nil t))
      (agent-workspace--monitor-wrong "its %s is t or nil, not %s" key
                                      (agent-workspace--monitor-show (plist-get props key)))))
  (when-let* (((plist-get props :off))
              (other (cl-loop for (key _) on props by #'cddr
                              unless (memq key '(:version :off)) return key)))
    (agent-workspace--monitor-wrong "an :off t file turns its monitor off and has nothing else, not %s" other))
  (when-let* ((why (car (agent-workspace--monitor-blocking text))))
    (agent-workspace--monitor-wrong "%s" why))
  props)

(defun agent-workspace--monitor-fill (monitor props)
  "MONITOR (a plist) as PROPS, its form's keys (checked), say: it, its keys set.
A temporary one's (its :temporary) has how it ends and who made it too.
A user error saying what's wrong with it."
  (let* ((temporary (plist-get monitor :temporary))
         (when (plist-get props :when))
         (do (plist-get props :do))
         (tries (if (plist-member props :tries) (plist-get props :tries) 1))
         (cooldown (if (plist-member props :cooldown) (plist-get props :cooldown) agent-workspace--monitor-cooldown))
         (then (plist-get props :then))
         (schedule (agent-workspace--monitor-schedule-p when)))
    (when-let* ((why (or (and (not (plist-member props :when)) "it has no :when: (:when (:stalled 20)), say")
                         (and (not (plist-member props :do)) "it has no :do: (:do (:send \"...\")), say")
                         (agent-workspace--monitor-when-problem when)
                         (agent-workspace--monitor-do-problem do (agent-workspace--monitor-no-agent when))
                         (and (not (and (natnump tries) (> tries 0)))
                              (format "its :tries is how many at most, 1 or more, not %s"
                                      (agent-workspace--monitor-show tries)))
                         (and (not (agent-workspace--monitor-minutes-p cooldown))
                              (format "its :cooldown is minutes above 0, not %s"
                                      (agent-workspace--monitor-show cooldown)))
                         (agent-workspace--monitor-then-problem then)
                         (and temporary (agent-workspace--monitor-temporary-problem props)))))
      (agent-workspace--monitor-wrong "%s" why))
    (plist-put monitor :when (agent-workspace--monitor-plain when))
    (plist-put monitor :do (if (agent-workspace--monitor-code-p do) do (agent-workspace--monitor-plain do)))
    (plist-put monitor :tries tries)
    (plist-put monitor :cooldown cooldown)
    (plist-put monitor :then (agent-workspace--monitor-plain then))
    (when temporary
      (plist-put monitor :once (plist-get props :once))
      (plist-put monitor :until (agent-workspace--monitor-time (plist-get props :until)))
      (plist-put monitor :made-by (agent-workspace--monitor-plain (plist-get props :made-by)))
      (plist-put monitor :made (agent-workspace--monitor-time (plist-get props :made))))
    (plist-put monitor :warnings
               (and schedule (or (> tries 1) then)
                    (list "its :tries and :then count for an agent's event: a schedule fires each time it comes")))
    monitor))

(defun agent-workspace--monitor-parse (monitor text)
  "MONITOR (a plist) as TEXT, its one file's, says: it, its keys set.
A temporary one's (its :temporary) has how it ends and who made it too.
A user error saying what's wrong with it."
  (agent-workspace--monitor-fill
   monitor (agent-workspace--monitor-props (agent-workspace--monitor-form text) text
                                           (plist-get monitor :temporary))))

(defun agent-workspace--monitor-layer (file &optional origin)
  "FILE, a monitor's, read, never evaluated: a plist, one of its layers.

FILE, a monitor's, read, never evaluated: a plist, one of its layers.
:origin, ORIGIN or where FILE is (starter, project or local); :file;
:hash, the sha256 of its content as read (its code, as let run); :props,
its form's keys, checked as a file's (`agent-workspace--monitor-props');
:temporary, a local one with a temporary monitor's keys (:once, :until,
:made-by, :made); :problem, what's wrong with it, nil if nothing.
\(:origin project :file \"/p/.agent-workspace/monitors/stuck-on-issue.el\"
:hash \"9f2c...\" :props (:version 1 :extends t :when (:stalled 30)) ...)."
  (let* ((origin (or origin (agent-workspace--monitor-origin file)))
         (bytes (with-temp-buffer
                  (set-buffer-multibyte nil)
                  (insert-file-contents-literally file)
                  (buffer-string)))
         (layer (list :origin origin :file file :hash (secure-hash 'sha256 bytes)
                      :props nil :temporary nil :problem nil)))
    (condition-case err
        (let* ((text (decode-coding-string bytes 'utf-8))
               (props (agent-workspace--monitor-form text))
               (temporary (and (eq origin 'local) (agent-workspace--monitor-temporary-props-p props))))
          (plist-put layer :temporary temporary)
          (plist-put layer :props (agent-workspace--monitor-props props text temporary)))
      (user-error (plist-put layer :problem (error-message-string err))))
    layer))

(defun agent-workspace--monitor-layers-shown (layers)
  "LAYERS, a monitor's files read, as its status gives them: a plist each.
:origin, :file; :how, what it does to the one before it: nil (the
first), `replaces', `extends' (:keys, those it changes) or `off'."
  (let ((first t))
    (mapcar (lambda (layer)
              (let ((props (plist-get layer :props)))
                (prog1 (list :origin (plist-get layer :origin) :file (plist-get layer :file)
                             :how (cond ((plist-get props :off) 'off)
                                        ((plist-get props :extends) 'extends)
                                        ((not first) 'replaces))
                             :keys (and (plist-get props :extends)
                                        (cl-loop for (key _) on props by #'cddr
                                                 unless (memq key '(:version :extends)) collect key)))
                  (setq first nil))))
            layers)))

(defun agent-workspace--monitor-build (name layers)
  "The monitor NAME from LAYERS, its files read, in order: a plist.

The monitor NAME from LAYERS, its files read
\(`agent-workspace--monitor-layer'), in order: the starter's, the
project's, your local one, a later one acting on the one before it.  A
file of its own replaces it whole; one with :extends t changes only the
keys it gives, the rest as before; one with :off t turns it off.  The
last decides: one after an :off replaces or changes the one before the
:off, on again.

A plist: :name; :file, :origin and :temporary, the last file's; :hash,
the last file's sha256, or of all their sha256 when they're more than
one; :layers (`agent-workspace--monitor-layers-shown'); :runs-from, the
files whose code it runs (:origin, :file, :hash: from the last that
replaced it whole, those after that change it), each let run unless a
starter's; :off, the file that turned it off (:origin, :file), or nil;
:when, :do, :tries, :cooldown, :then, :warnings; a temporary one's :once,
:until (a `float-time'), :made-by, :made; :problem, what's wrong with
it (refused), nil if nothing, a file's before the last said with where
it is.  Then what it does, nil yet: :status, :why, :due, :episodes,
:pending, :last, :function, :check (its command's run: :process, :due,
:passed), :ended (why it ends, once it does).
\(:name \"stuck-on-issue\"
:file \"/p/.agent-workspace/monitors/stuck-on-issue.el\" :origin project
:when (:stalled 30) :do (:send \"...\" :to \"#lead\")
:tries 3 :cooldown 15 :then (:tell-user) ...)."
  (let* ((last (car (last layers)))
         (monitor (list :name name :file (plist-get last :file) :origin (plist-get last :origin)
                        :hash (if (cdr layers)
                                  (secure-hash 'sha256 (mapconcat (lambda (layer) (plist-get layer :hash)) layers " "))
                                (plist-get last :hash))
                        :layers (agent-workspace--monitor-layers-shown layers) :runs-from nil :off nil
                        :when nil :do nil :tries 1 :cooldown agent-workspace--monitor-cooldown :then nil
                        :temporary (plist-get last :temporary)
                        :once nil :until nil :made-by nil :made nil
                        :warnings nil :problem nil
                        :status nil :why nil :due nil :episodes nil :pending nil :last nil :function nil
                        :check nil :ended nil))
         (props nil)
         (off nil)
         (runs nil))
    (condition-case err
        (progn
          (dolist (layer layers)
            (when-let* ((problem (plist-get layer :problem)))
              (agent-workspace--monitor-wrong
               "%s" (if (eq layer last)
                        problem
                      (format "%s: %s" (agent-workspace--monitor-place (plist-get layer :origin) name) problem))))
            (let ((given (plist-get layer :props)))
              (cond ((plist-get given :off)
                     (unless props
                       (agent-workspace--monitor-wrong "its :off t turns off nothing: there's no monitor %s before it"
                                                       name))
                     (setq off layer))
                    ((plist-get given :extends)
                     (unless props
                       (agent-workspace--monitor-wrong
                        "its :extends t changes nothing: there's no monitor %s before it" name))
                     (setq props (copy-sequence props))
                     (cl-loop for (key value) on given by #'cddr
                              unless (memq key '(:version :extends))
                              do (setq props (plist-put props key value)))
                     (setq off nil
                           runs (append runs (list layer))))
                    (t (setq props given
                             off nil
                             runs (list layer))))))
          (plist-put monitor :runs-from (mapcar (lambda (layer)
                                                  (list :origin (plist-get layer :origin) :file (plist-get layer :file)
                                                        :hash (plist-get layer :hash)))
                                                runs))
          (if (not off)
              (agent-workspace--monitor-fill monitor props)
            (plist-put monitor :off (list :origin (plist-get off :origin) :file (plist-get off :file)))
            ;; Off, what it would do still shown, if it reads.
            (condition-case nil
                (agent-workspace--monitor-fill monitor props)
              (user-error nil))))
      (user-error (plist-put monitor :problem (error-message-string err))))
    monitor))

(defun agent-workspace--monitor-read (file)
  "FILE, a monitor's, read alone, never evaluated: a plist.
As `agent-workspace--monitor-build' gives it, FILE its one layer, its
origin where it is (starter, project or local)."
  (agent-workspace--monitor-build (file-name-base file) (list (agent-workspace--monitor-layer file))))

(defun agent-workspace--monitor-starters (project)
  "The starters' files, read (`agent-workspace--monitor-layer'), by their names.
Their folder gone, those PROJECT's crew last read, if it's open: a
package being rebuilt isn't its starters removed."
  (let ((state (agent-workspace--monitors-state project))
        (folder agent-workspace-starter-monitors-directory))
    (if (and state folder (not (file-directory-p folder)))
        (plist-get state :starters)
      (let ((layers (mapcar (lambda (file) (agent-workspace--monitor-layer file 'starter))
                            (agent-workspace--monitor-starter-files))))
        (when state
          (plist-put state :starters layers))
        layers))))

(defun agent-workspace--monitor-sources (project)
  "PROJECT's monitors' files, read, by their names: ((NAME . LAYERS)...).

PROJECT's monitors' files, read (`agent-workspace--monitor-layer'),
gathered by their names: ((NAME . LAYERS)...), LAYERS a monitor's files
in order, the starter's (`agent-workspace-starter-monitors-directory'),
the project's, your local one.  A temporary one, in your local folder
too, is a monitor of its own, left out when named as another: names are
unique.  Those not temporary by their names, then the temporary ones."
  (let ((root (agent-workspace--root project))
        (names nil))
    (cl-flet ((add (layer)
                (let ((cell (assoc (file-name-base (plist-get layer :file)) names)))
                  (if cell
                      (setcdr cell (append (cdr cell) (list layer)))
                    (push (list (file-name-base (plist-get layer :file)) layer) names)))))
      (mapc #'add (agent-workspace--monitor-starters root))
      (dolist (file (agent-workspace--monitor-folder-files (agent-workspace--monitors-folder root)))
        (add (agent-workspace--monitor-layer file 'project)))
      (dolist (file (agent-workspace--monitor-folder-files (agent-workspace--monitors-local-folder root)))
        (let ((layer (agent-workspace--monitor-layer file 'local)))
          (unless (and (plist-get layer :temporary) (assoc (file-name-base file) names))
            (add layer)))))
    (let ((sources (sort names (lambda (a b) (string< (car a) (car b))))))
      (cl-flet ((temporary-p (source) (plist-get (cadr source) :temporary)))
        (append (seq-remove #'temporary-p sources) (seq-filter #'temporary-p sources))))))

(defun agent-workspace--monitors-built (project)
  "PROJECT's monitors as their files make them: plists, by their names.
Each as `agent-workspace--monitor-build' gives it."
  (mapcar (lambda (source) (agent-workspace--monitor-build (car source) (cdr source)))
          (agent-workspace--monitor-sources project)))

;; ====== IN WORDS ======

(defun agent-workspace--monitor-minutes-text (minutes)
  "MINUTES as a monitor says them: \"20m\", \"1h\", \"1h 30m\"."
  (agent-workspace--pulse-duration (* 60 minutes)))

(defun agent-workspace--monitor-when-text (when)
  "WHEN, a monitor's :when, in words: \"stalled 20m\", \"daily at 09:00\"."
  (pcase when
    (`(:every ,n) (format "every %s" (agent-workspace--monitor-minutes-text n)))
    (`(:daily ,at) (format "daily at %s" at))
    (`(:stalled ,n) (format "stalled %s" (agent-workspace--monitor-minutes-text n)))
    (`(:hand ,n) (format "a hand raised %s" (agent-workspace--monitor-minutes-text n)))
    (`(:stuck) "stuck")
    (`(:issue-closed ,id) (format "%s closed" id))
    (`(:agent-rest ,name) (format "%s at rest" name))
    (`(:idle ,n . ,keys)
     (format "idle %s%s" (agent-workspace--monitor-minutes-text n)
             (if-let* ((agents (plist-get keys :agents))) (format " (%s)" (string-join agents ", ")) "")))
    (`(:leftover ,n) (format "waiting on leftover work %s" (agent-workspace--monitor-minutes-text n)))
    (`(:check ,command . ,keys)
     (format "check every %s: %s"
             (agent-workspace--monitor-minutes-text (or (plist-get keys :every) agent-workspace--monitor-check-minutes))
             (agent-workspace--monitor-text-start (agent-workspace--monitor-command-text command))))
    (_ "")))

(defun agent-workspace--monitor-command-text (command)
  "COMMAND, a check's (a string, or a list), as a line: \"make test\"."
  (if (stringp command) command (mapconcat #'shell-quote-argument command " ")))

(defun agent-workspace--monitor-clock (time &optional now)
  "TIME, a `float-time', as a monitor's end says it, by NOW.
\"18:30\" today, \"2026-12-20 09:00\" another day."
  (format-time-string (if (equal (format-time-string "%F" time) (format-time-string "%F" (or now (float-time))))
                          "%H:%M" "%F %H:%M")
                      time))

(defun agent-workspace--monitor-ends-text (monitor &optional now)
  "How MONITOR, a temporary one, ends, in words, by NOW; nil if it's not.
\"once\", \"until 18:30\", \"once, until 18:30\"."
  (when (plist-get monitor :temporary)
    (string-join (delq nil (list (and (plist-get monitor :once) "once")
                                 (and (plist-get monitor :until)
                                      (concat "until " (agent-workspace--monitor-clock (plist-get monitor :until) now)))))
                 ", ")))

(defun agent-workspace--monitor-origin-text (monitor)
  "Where MONITOR comes from, in words: its first file, then what each did.
\"starter\", \"project\", \"temporary\"; \"starter, :when changed by
project\", \"starter, replaced by local\", \"starter, turned off by
project\"."
  (if (plist-get monitor :temporary)
      "temporary"
    (mapconcat (lambda (layer)
                 (let ((origin (symbol-name (plist-get layer :origin))))
                   (pcase (plist-get layer :how)
                     ('replaces (concat "replaced by " origin))
                     ('extends (if-let* ((keys (plist-get layer :keys)))
                                   (format "%s changed by %s" (mapconcat #'symbol-name keys ", ") origin)
                                 (concat "extended by " origin)))
                     ('off (concat "turned off by " origin))
                     (_ origin))))
               (plist-get monitor :layers) ", ")))

(defun agent-workspace--monitor-text-start (text)
  "TEXT's first line, cut to 50 characters."
  (truncate-string-to-width (car (split-string (string-trim text) "\n")) 50 nil nil "…"))

(defun agent-workspace--monitor-do-text (do &optional whole)
  "DO, a monitor's :do, in words: \"send: You've shown...\", \"workflow review\".
A message's text cut to its first line's 50 characters; WHOLE, all of
it, every line (\"send to ada: Monitor stuck-on-issue: an agent has stalled
\(below). Check it...\" to its end, the monitors' pane's)."
  (pcase do
    (`(:send ,text . ,keys)
     (format "send%s: %s" (if (plist-get keys :to) (concat " to " (plist-get keys :to)) "")
             (if whole (string-trim text) (agent-workspace--monitor-text-start text))))
    (`(:workflow ,name . ,keys)
     (format "workflow %s%s" name (pcase (plist-get keys :issue)
                                    ('nil "")
                                    ('it " on its issue")
                                    (issue (concat " on " issue)))))
    (`(:tell-user . ,_) "tell you")
    (`(:restart . ,_) "start it again, fresh")
    ((pred agent-workspace--monitor-code-p) "its function")
    (_ "")))

(defun agent-workspace--monitor-event-text (event)
  "EVENT, what a monitor fired on, in words: \"linus stalled 22m\".
Fired by you (x in the monitors' pane), said: \"every 1h, run by you\"."
  (let ((name (and (plist-get event :agent) (agent-workspace-agent-name (plist-get event :agent)))))
    (concat (pcase (plist-get event :kind)
              ('every (format "every %s" (agent-workspace--monitor-minutes-text (plist-get event :minutes))))
              ('daily (format "daily at %s" (plist-get event :at)))
              ('stalled (format "%s stalled %s" name (agent-workspace--pulse-duration (plist-get event :seconds))))
              ('hand (format "%s's hand raised %s" name (agent-workspace--pulse-duration (plist-get event :seconds))))
              ('stuck (format "%s stuck" name))
              ('rest (format "%s at rest (%s)" name (agent-workspace--monitor-rest-text (plist-get event :state))))
              ('idle (format "%s idle %s" name (agent-workspace--pulse-duration (plist-get event :seconds))))
              ('leftover (format "%s waiting %s on %s" name (agent-workspace--pulse-duration (plist-get event :seconds))
                                 (agent-workspace--monitor-leftover-on event)))
              ('issue-closed (format "%s closed" (plist-get event :issue)))
              ('check (format "its check passed: %s"
                              (agent-workspace--monitor-text-start
                               (agent-workspace--monitor-command-text (plist-get event :command)))))
              (_ ""))
            (if (plist-get event :by-you) ", run by you" ""))))

(defun agent-workspace--monitor-leftover-on (event)
  "What EVENT's agent, a leftover's, waits on, in words: \"1 command\".
Not known: \"its background work\"."
  (if-let* ((on (plist-get event :on))
            ((not (string-empty-p on))))
      on
    "its background work"))

(defun agent-workspace--monitor-rest-text (state)
  "STATE, an agent's at rest, in words: \"at the desk\", \"done\", \"napping\"."
  (pcase state ('desk "at the desk") ('done "done") ('nap "napping") (_ (format "%s" state))))

(defun agent-workspace--monitor-about (monitor event)
  "EVENT, what MONITOR fired on, as an agent not EVENT's own is told it.
The lines under the text it's sent: who it's about (its name and role),
its issue, what happened to it, the try.  For linus stalled:

  Monitor stuck-on-issue, about linus (builder):
  - Its issue: p-1 (Fix the lexer)
  - Stalled 25m: no tool call, no change of state, no commit (on: make test)
  - Try 1 of 3

A command run too long: \"- Stalled: its command \\=`make test\\=` has run
22m; it usually takes 4m\"; a hand: \"- Its hand raised 30m\"; stuck: \"-
Stuck: Connection lost\"; at rest: \"- At rest: at the desk\"; idle: \"-
Idle 12m: done\"; a leftover: \"- Waiting 6m on what it left running: 1
command\"; fired by you, \"- Fired by the user, by hand\" instead of its
try."
  (let* ((agent (plist-get event :agent))
         (title (agent-workspace-agent-issue-title agent))
         (on (plist-get event :on))
         (time (agent-workspace--pulse-duration (or (plist-get event :seconds) 0))))
    (concat
     (format "Monitor %s, about %s (%s):" (plist-get monitor :name) (agent-workspace-agent-name agent)
             (agent-workspace-role-text agent))
     (mapconcat
      (lambda (line) (concat "\n- " line))
      (delq nil
            (list
             (if-let* ((issue (plist-get event :issue)))
                 (format "Its issue: %s%s" issue (if (and title (not (string-empty-p title))) (format " (%s)" title) ""))
               "It holds no issue")
             (pcase (plist-get event :kind)
               ('stalled
                (if (plist-get event :command)
                    (format "Stalled: its command `%s` has run %s; %s" on time
                            (if-let* ((usual (plist-get event :usual)))
                                (format "it usually takes %s" (agent-workspace--pulse-duration usual))
                              "its usual time isn't known yet"))
                  (format "Stalled %s: no tool call, no change of state, no commit%s" time
                          (if (or (null on) (string-empty-p on) (equal on title)) "" (format " (on: %s)" on)))))
               ('hand (format "Its hand raised %s" time))
               ('rest (format "At rest: %s" (agent-workspace--monitor-rest-text (plist-get event :state))))
               ('idle (format "Idle %s: %s" time (agent-workspace--monitor-rest-text (plist-get event :state))))
               ('leftover (format "Waiting %s on what it left running: %s" time
                                  (agent-workspace--monitor-leftover-on event)))
               ('stuck (if-let* ((why (plist-get event :error))
                                 ((not (string-empty-p (string-trim why)))))
                           (concat "Stuck: " (car (split-string (string-trim why) "\n")))
                         "Stuck")))
             (cond ((plist-get event :try) (format "Try %d of %d" (plist-get event :try) (plist-get monitor :tries)))
                   ((plist-get event :by-you) "Fired by the user, by hand"))))
      ""))))

;; ====== ITS STATUS ======

(defun agent-workspace--monitors-paused (project)
  "PROJECT's paused monitors' names: its crew.json's, read the first time."
  (let* ((root (agent-workspace--root project))
         (paused (gethash root agent-workspace--monitors-paused :unread)))
    (if (eq paused :unread)
        (puthash root (and (fboundp 'agent-workspace-crew-read)
                           (plist-get (car (agent-workspace-crew-read root t)) :paused-monitors))
                 agent-workspace--monitors-paused)
      paused)))

(defun agent-workspace--monitor-untrusted (monitor)
  "MONITOR's files whose code isn't let run yet: those of its :runs-from.
A starter's runs: the package's own.  Another's, its project trusted, or
its file as read."
  (seq-remove (lambda (layer)
                (or (eq (plist-get layer :origin) 'starter)
                    (agent-ui-dashboard-trusted-p (plist-get layer :file) (plist-get layer :hash))))
              (plist-get monitor :runs-from)))

(defun agent-workspace--monitor-trusted-p (monitor)
  "Non-nil if MONITOR's code may run: each of its files', a starter's always.
Its project trusted, or each of its files as read."
  (not (agent-workspace--monitor-untrusted monitor)))

(defun agent-workspace--monitor-status-now (project monitor)
  "MONITOR's status in PROJECT, and why: (STATUS . WHY).
`refused' (wrong, or it calls what waits), `off' (a file of its name
turned it off: \"turned off by .agent-workspace/monitors/stuck-on-issue.el\"),
`paused', `untrusted' or `on'."
  (cond ((plist-get monitor :problem) (cons 'refused (plist-get monitor :problem)))
        ((when-let* ((off (plist-get monitor :off)))
           (cons 'off (concat "turned off by "
                              (agent-workspace--monitor-place (plist-get off :origin) (plist-get monitor :name))))))
        ((member (plist-get monitor :name) (agent-workspace--monitors-paused project)) (cons 'paused nil))
        ((not (agent-workspace--monitor-trusted-p monitor))
         (cons 'untrusted "not trusted yet: M-x agent-workspace-trust-monitor lets it run"))
        (t (cons 'on nil))))

(defun agent-workspace--monitor-next-try (monitor)
  "When MONITOR next tries an event already begun, a `float-time', or nil.
Not one :held: its next try waits for its agent, not its cooldown."
  (let ((cooldown (* 60 (plist-get monitor :cooldown))))
    (cl-loop for (_ . episode) in (plist-get monitor :episodes)
             when (and (plist-get episode :last)
                       (not (plist-get episode :held))
                       (or (< (plist-get episode :tries) (plist-get monitor :tries))
                           (and (plist-get monitor :then) (not (plist-get episode :told)))))
             minimize (+ (plist-get episode :last) cooldown))))

(defun agent-workspace--monitor-public (project monitor)
  "MONITOR of PROJECT as `agent-workspace-monitors' gives it, a plist."
  (list :name (plist-get monitor :name)
        :file (plist-get monitor :file)
        :project (agent-workspace--root project)
        :origin (plist-get monitor :origin)
        :layers (plist-get monitor :layers)
        :origin-text (agent-workspace--monitor-origin-text monitor)
        :off (plist-get (plist-get monitor :off) :file)
        :status (plist-get monitor :status)
        :why (plist-get monitor :why)
        :trusted (and (not (plist-get monitor :problem)) (agent-workspace--monitor-trusted-p monitor))
        :paused (and (member (plist-get monitor :name) (agent-workspace--monitors-paused project)) t)
        :when (plist-get monitor :when)
        :do (if (agent-workspace--monitor-code-p (plist-get monitor :do)) 'function (plist-get monitor :do))
        :tries (plist-get monitor :tries)
        :cooldown (plist-get monitor :cooldown)
        :then (plist-get monitor :then)
        :when-text (agent-workspace--monitor-when-text (plist-get monitor :when))
        :do-text (agent-workspace--monitor-do-text (plist-get monitor :do))
        :temporary (and (plist-get monitor :temporary) t)
        :once (plist-get monitor :once)
        :until (plist-get monitor :until)
        :made-by (plist-get monitor :made-by)
        :ends-text (agent-workspace--monitor-ends-text monitor)
        :last (plist-get monitor :last)
        :next (and (eq (plist-get monitor :status) 'on)
                   (or (plist-get monitor :due) (agent-workspace--monitor-next-try monitor)))
        :warnings (plist-get monitor :warnings)))

(defun agent-workspace--monitor-changed (project monitor)
  "MONITOR of PROJECT changed: said to `agent-workspace-monitor-functions'."
  (agent-workspace--run-hook agent-workspace--monitor-handlers 'agent-workspace-monitor-functions
                             (agent-workspace--root project) (agent-workspace--monitor-public project monitor)))

(defun agent-workspace--monitor-say (project monitor text &rest keys)
  "TEXT said in PROJECT's room, of MONITOR: KEYS its :to (an agent's name), :level."
  (when (fboundp 'agent-workspace-room-post)
    (apply #'agent-workspace-room-post project :kind 'monitor :monitor (plist-get monitor :name) :text text keys)))

(defun agent-workspace--monitor-said-once (project monitor status why)
  "MONITOR of PROJECT not run (STATUS, WHY) said in its room, once for its content."
  (let* ((root (agent-workspace--root project))
         (key (list (plist-get monitor :name) status (plist-get monitor :hash)))
         (said (gethash root agent-workspace--monitors-said)))
    (unless (member key said)
      (puthash root (cons key said) agent-workspace--monitors-said)
      (agent-workspace--monitor-say project monitor
                                    (pcase status
                                      ('untrusted "not run: not trusted yet (M-x agent-workspace-trust-monitor)")
                                      (_ (concat "refused: " why)))
                                    :level 'warning))))

(defun agent-workspace--monitor-update (project monitor now)
  "MONITOR's status in PROJECT worked out again at NOW: a change told.
On, its schedule starts from NOW if it has no next firing (turned on,
its file changed); off (paused...), it forgets the events it was trying."
  (pcase-let ((`(,status . ,why) (agent-workspace--monitor-status-now project monitor)))
    (if (eq status 'on)
        (unless (plist-get monitor :due)
          (plist-put monitor :due (agent-workspace--monitor-due monitor now now)))
      (plist-put monitor :due nil)
      (plist-put monitor :episodes nil))
    (unless (and (eq status (plist-get monitor :status)) (equal why (plist-get monitor :why)))
      (plist-put monitor :status status)
      (plist-put monitor :why why)
      (when (memq status '(untrusted refused))
        (agent-workspace--monitor-said-once project monitor status why))
      (agent-workspace--monitor-changed project monitor))))

;; ====== WHEN ======

(defun agent-workspace--monitor-next-time-of-day (at now)
  "The first time of day AT (\"HH:MM\") after NOW, a `float-time', here."
  (pcase-let* ((`(,hours . ,minutes) (agent-workspace--monitor-time-of-day at))
               (day (decode-time now)))
    (cl-flet ((at (days) (float-time (encode-time (list 0 minutes hours (+ (decoded-time-day day) days)
                                                        (decoded-time-month day) (decoded-time-year day)
                                                        nil -1 nil)))))
      (let ((today (at 0)))
        (if (> today now) today (at 1))))))

(defun agent-workspace--monitor-due (monitor from now)
  "MONITOR's next firing on its schedule after FROM, by NOW, or nil.
FROM: its last, or when it started.  Every 60 minutes: FROM's hour later,
or NOW's if that's gone by; daily at 09:00: the next 09:00 after NOW.  Not
a schedule: nil."
  (pcase (plist-get monitor :when)
    (`(:every ,minutes) (let ((next (+ from (* 60 minutes))))
                          (if (> next now) next (+ now (* 60 minutes)))))
    (`(:daily ,at) (agent-workspace--monitor-next-time-of-day at now))))

(defun agent-workspace--monitor-hand-since (agent now)
  "When AGENT raised its hand, a `float-time': NOW if it wasn't seen raising it."
  (or (gethash agent agent-workspace--monitor-hands)
      (puthash agent now agent-workspace--monitor-hands)))

(defun agent-workspace--monitor-agent-p (agent agents)
  "Non-nil if AGENTS, an (:idle ...)'s :agents, names AGENT or its #ROLE.
AGENTS nil: every agent.  (\"ada\" \"#lead\"): ada, and every lead."
  (or (null agents)
      (member (agent-workspace-agent-name agent) agents)
      (member (concat "#" (agent-workspace-agent-role agent)) agents)))

(defun agent-workspace--monitor-idle-since (agent)
  "When AGENT's idle stretch began, a `float-time', or nil if it isn't idle.
At the desk or done, since its session's last turn ended; a session that
has had no turn yet isn't idle (started again, fresh: nothing to forget)."
  (and (memq (agent-workspace-agent-state agent) agent-workspace--monitor-idle)
       (gethash agent agent-workspace--turn-ends)))

(defun agent-workspace--monitor-leftover (monitor agent minutes now)
  "MONITOR's (:leftover MINUTES) event for AGENT at NOW, a plist, or nil.

MONITOR's (:leftover MINUTES) event for AGENT at NOW, a plist, or nil.
AGENT loops, holds no issue, and waits on its background work MINUTES
since that wait began: it's given no issue meanwhile.  Begun (an
episode of MONITOR's for AGENT), the event lasts until AGENT rests (at
the desk, done or napping, nothing of it in the background, as the coordinator
sees it), its session stops, its loop is off or it holds an issue: in
the turn a try starts, and waiting again less than MINUTES, it's :held,
kept but not tried, so that its tries count on.  (:kind leftover :agent
AGENT :seconds 360 :since 1766512800.0 :on \"1 command\" ...)."
  (when-let* (((agent-workspace-loop-p agent))
              ((not (agent-workspace-agent-issue agent)))
              ((not (memq (agent-workspace-agent-state agent) '(asleep home)))))
    (let ((since (agent-workspace--background-since agent)))
      (cond ((and since (>= (- now since) (* 60 minutes)))
             (list :kind 'leftover :agent agent :issue nil :seconds (- now since) :minutes minutes :since since
                   :on (agent-workspace--background-words agent)))
            ((and (assq agent (plist-get monitor :episodes))
                  (not (and (memq (agent-workspace-agent-state agent) agent-workspace--monitor-rest)
                            (not (agent-workspace--background-p agent)))))
             (list :kind 'leftover :agent agent :issue nil :minutes minutes :since since :held t))))))

(defun agent-workspace--monitor-event (monitor agent now)
  "MONITOR's crew event for AGENT at NOW, a plist, or nil if there's none.
:kind (stalled, hand, stuck, rest, idle, leftover), :agent, :issue,
:seconds (how long), :minutes (the monitor's), :on (what it's stalled
on, or a leftover waits on), :command (non-nil: :on is a command run
past its limit) and :usual (how long that usually takes, seconds, nil if
not known), :error (stuck), :state (at rest, idle), :since (idle: when
its last turn ended; a leftover: when its wait began), :held (a
leftover's lasting, not tried now: `agent-workspace--monitor-leftover')."
  (let ((issue (agent-workspace-agent-issue agent)))
    (pcase (plist-get monitor :when)
      (`(:stalled ,minutes)
       (when-let* ((stall (let ((agent-workspace-stall-minutes minutes))
                            (agent-workspace--stall agent now))))
         (list :kind 'stalled :agent agent :issue issue :seconds (plist-get stall :seconds) :minutes minutes
               :on (plist-get stall :on) :command (plist-get stall :command) :usual (plist-get stall :usual))))
      (`(:hand ,minutes)
       (when-let* (((eq (agent-workspace-agent-state agent) 'hand))
                   (seconds (- now (agent-workspace--monitor-hand-since agent now)))
                   ((>= seconds (* 60 minutes))))
         (list :kind 'hand :agent agent :issue issue :seconds seconds :minutes minutes)))
      (`(:stuck)
       (when (eq (agent-workspace-agent-state agent) 'stuck)
         (list :kind 'stuck :agent agent :issue issue :error (agent-workspace-agent-error agent))))
      (`(:agent-rest ,name)
       (when (and (equal (agent-workspace-agent-name agent) name)
                  (memq (agent-workspace-agent-state agent) agent-workspace--monitor-rest))
         (list :kind 'rest :agent agent :issue issue :state (agent-workspace-agent-state agent))))
      (`(:idle ,minutes . ,keys)
       (when-let* (((agent-workspace--monitor-agent-p agent (plist-get keys :agents)))
                   (since (agent-workspace--monitor-idle-since agent))
                   ((>= (- now since) (* 60 minutes))))
         (list :kind 'idle :agent agent :issue issue :state (agent-workspace-agent-state agent)
               :seconds (- now since) :minutes minutes :since since)))
      (`(:leftover ,minutes) (agent-workspace--monitor-leftover monitor agent minutes now)))))

(defun agent-workspace--monitor-occurring (project monitor now)
  "MONITOR's events happening in PROJECT at NOW: ((KEY . EVENT)...).
An agent's event keyed by its agent, for each agent it's on; a check's or
an issue's (no agent's) by t, while its last run passed."
  (if (agent-workspace--monitor-checked-p (plist-get monitor :when))
      (when (plist-get (plist-get monitor :check) :passed)
        (list (cons t (pcase (plist-get monitor :when)
                        (`(:issue-closed ,id) (list :kind 'issue-closed :issue id))
                        (`(:check ,command . ,_) (list :kind 'check :command command))))))
    (seq-keep (lambda (agent) (when-let* ((event (agent-workspace--monitor-event monitor agent now)))
                                (cons agent event)))
              (agent-workspace-agents project))))

;; ====== DOING ======

(defun agent-workspace--monitor-sent (words text)
  "What a firing that sent TEXT did, WORDS saying to whom: a plist.
:did, WORDS then TEXT's first line cut to 50 characters, as the room
says it (\"sent ada: Monitor stuck-on-issue: an agent has stalled (below).
Ch…\"); :did-whole, WORDS then TEXT whole, every line, as the monitors'
pane shows it (\"sent ada: Monitor stuck-on-issue: ...\" to its end),
nil when it's :did."
  (let ((did (concat words ": " (agent-workspace--monitor-text-start text)))
        (whole (concat words ": " (string-trim text))))
    (list :did did :did-whole (unless (equal whole did) whole))))

(defun agent-workspace--monitor-no-role (project to)
  "The role TO names (\"#lead\": \"lead\") if PROJECT's crew has none of it.
nil if TO is an agent's name, #all, an agent's #NAME, or a role the crew
has an agent of."
  (when-let* (((stringp to))
              ((string-match "\\`#\\([a-z][a-z0-9-]*\\)\\'" to))
              (name (match-string 1 to))
              ((not (equal name "all")))
              ((not (agent-workspace-agent name project)))
              (role (string-remove-suffix "s" name))
              ((not (seq-some (lambda (agent) (equal (agent-workspace-agent-role agent) role))
                              (agent-workspace-agents project)))))
    role))

(defun agent-workspace--monitor-send (project monitor text to event)
  "MONITOR's TEXT sent in PROJECT as the room sends it: to TO, or EVENT's agent.
TO: an agent's name, #ROLE (its first free agent) or #all.  An agent
other than EVENT's gets TEXT with what EVENT is about under it
\(`agent-workspace--monitor-about'); EVENT's own agent, and anyone on a
schedule (no agent's event), TEXT alone.  What it did, a plist: :did, in
words (\"sent linus: You've shown...\"), and :did-whole
\(`agent-workspace--monitor-sent'); :agents, those it reached.  A user
error if it reached none.  TO a #ROLE the crew has no agent of: you're
told instead (\"Monitor stuck-on-issue: linus stalled 25m (no lead in the crew
to send it to)\"), :did \"no lead in the crew: told you\", :told."
  (if-let* ((role (agent-workspace--monitor-no-role project to)))
      (progn
        (agent-workspace--monitor-tell project monitor
                                       (format "%s (no %s in the crew to send it to)"
                                               (agent-workspace--monitor-event-text event) role))
        (list :did (format "no %s in the crew: told you" role) :told t :settled t))
    (agent-workspace--monitor-send-to project monitor text to event)))

(defun agent-workspace--monitor-send-to (project monitor text to event)
  "MONITOR's TEXT sent in PROJECT to TO, or EVENT's agent: what it did.
See `agent-workspace--monitor-send'."
  (pcase-let ((`(,agents . ,why)
               (cond (to (agent-workspace--recipients
                          project (concat (if (string-prefix-p "#" to) "" "#") to " " text)))
                     ((plist-get event :agent) (cons (list (plist-get event :agent)) text))
                     (t (cons nil "no agent to send it to"))))
              (about (and to (plist-get event :agent)
                          (concat (string-trim-right text) "\n\n" (agent-workspace--monitor-about monitor event)))))
    (unless agents (agent-workspace--monitor-wrong "%s" why))
    (let (reached said failed)
      (dolist (agent agents)
        (condition-case err
            (let ((how (agent-workspace-send agent (if (and about (not (eq agent (plist-get event :agent)))) about text)
                                             :submit t)))
              (push agent reached)
              (push (concat (agent-workspace-agent-name agent) (if (eq how 'queued) " (queued: busy)" "")) said))
          (user-error (push (format "%s: %s" (agent-workspace-agent-name agent) (error-message-string err))
                            failed))))
      (unless reached
        (agent-workspace--monitor-wrong "not sent: %s" (string-join (nreverse failed) "; ")))
      (append (agent-workspace--monitor-sent
               (concat "sent " (string-join (nreverse said) ", ")
                       (if failed (format " (not sent: %s)" (string-join (nreverse failed) "; ")) ""))
               text)
              (list :agents (nreverse reached))))))

(defun agent-workspace--monitor-send-as (project monitor text to event)
  "MONITOR's TEXT sent in PROJECT as the message of its maker, an agent.
To TO (an agent's name, #ROLE), or EVENT's agent: as the maker's message
\(`agent-workspace-message-send'), the crew's talk switch applying (off:
refused; ask: waiting for your OK), with what EVENT is about under it
when it's another agent's.  To the maker itself, as the room sends it.
What it did, a plist (:did, :did-whole: `agent-workspace--monitor-sent',
TEXT without what EVENT is about); a user error if it wasn't sent."
  (let* ((maker (plist-get monitor :made-by))
         (sender (or (agent-workspace-agent maker project)
                     (agent-workspace--monitor-wrong "its maker, %s, isn't in the crew" maker)))
         (agent (plist-get event :agent))
         (target (or to (and agent (agent-workspace-agent-name agent))
                     (agent-workspace--monitor-wrong "no agent to send it to")))
         (message (if (and agent (not (equal target (agent-workspace-agent-name agent))))
                      (concat (string-trim-right text) "\n\n" (agent-workspace--monitor-about monitor event))
                    text)))
    (if (equal target maker)
        (progn (agent-workspace-send sender message :submit t)
               (agent-workspace--monitor-sent (concat "sent " maker) text))
      (let ((result (agent-workspace-message-send sender target message)))
        (agent-workspace--monitor-sent
         (format "%s's message to %s%s" maker target
                 (if (equal (plist-get result :state) "waiting") " waits for your OK" ""))
         text)))))

(defun agent-workspace--monitor-workflow (project name keys event)
  "Workflow NAME's run started in PROJECT, not waited for.
KEYS: its :issue (an id, or `it': EVENT's agent's issue), else its :input
\(:NAME VALUE...), the run of a workflow on no issue.  What it did, a
plist; a user error if it didn't start."
  (unless (or (fboundp 'agent-workflow-run-ticket) (require 'agent-workflow nil t))
    (agent-workspace--monitor-wrong "agent-workflow isn't installed: no workflow runs"))
  (let* ((root (agent-workspace--root project))
         (issue (pcase (plist-get keys :issue)
                  ('it (or (plist-get event :issue)
                           (agent-workspace--monitor-wrong "%s holds no issue"
                                                           (agent-workspace-agent-name (plist-get event :agent)))))
                  (issue issue)))
         (result (if issue
                     (agent-workflow-run-ticket (list issue) name root)
                   (agent-workflow-run name root
                                       (cl-loop for (key value) on (plist-get keys :input) by #'cddr
                                                collect (cons (substring (symbol-name key) 1)
                                                              (if (stringp value) value (format "%s" value))))))))
    (if-let* ((run (car (car result))))
        (list :did (format "started %s" (agent-workflow-run-name run)))
      (agent-workspace--monitor-wrong "not started: %s" (or (cdr (car (cdr result))) "refused")))))

(defun agent-workspace--monitor-call (project monitor event)
  "MONITOR's function called with its status and EVENT, in PROJECT's root.
Evaluated the first time it's called (once it may run).  What it did, a
plist, as it returned it: :did, in words (\"deleted 3 branches\"); :quiet
non-nil, nothing said in the room.  It returning anything else, or no
:did: (:did \"ran its function\")."
  (let* ((function (or (plist-get monitor :function)
                       (let ((function (eval (plist-get monitor :do) t)))
                         (plist-put monitor :function function)
                         function)))
         (default-directory (file-name-as-directory (agent-workspace--root project)))
         (result (funcall function (agent-workspace--monitor-public project monitor) event))
         (said (and (proper-list-p result) (keywordp (car result)) result))
         (did (plist-get said :did)))
    (list :did (if (and (stringp did) (not (string-blank-p did))) did "ran its function")
          :quiet (and (plist-get said :quiet) t))))

(defun agent-workspace--monitor-held (agent event)
  "Why AGENT, idle (EVENT), isn't started again now, or nil if nothing holds it.
Its hand raised, its turn started since EVENT, an event queued for it (the
inbox's, its own or its role's), a prompt in its session's queue, its
background work waited on, text typed at its prompt and not sent:
\"its prompt has text typed, not sent\"."
  (let ((state (agent-workspace-agent-state agent)))
    (cond ((eq state 'hand) "its hand is raised")
          ((or (eq state 'working)
               (not (eql (agent-workspace--monitor-idle-since agent) (plist-get event :since))))
           "its turn started since")
          ((agent-workspace--inbox-for agent (agent-workspace--inbox-waiting (agent-workspace-agent-project agent)))
           "an event is queued for it")
          ((agent-workspace--queued-p agent) "a prompt waits in its queue")
          ((agent-workspace--background-p agent) "it waits on its background work")
          ((agent-workspace--typed-p agent) "its prompt has text typed, not sent"))))

(defun agent-workspace--monitor-why (event)
  "Why EVENT's agent is started again, said with it: \"10m idle\", \"stuck\"."
  (let ((time (agent-workspace--pulse-duration (or (plist-get event :seconds) 0))))
    (pcase (plist-get event :kind)
      ('idle (format "%s idle" time))
      ('leftover (format "waiting %s on leftover work" time))
      ('stalled (format "stalled %s" time))
      ('hand (format "its hand raised %s" time))
      ('stuck "stuck")
      ('rest "at rest"))))

(defun agent-workspace--monitor-restart (event)
  "EVENT's agent started again, fresh, as r does: what it did, a plist.
Its worktree, branch and issue kept, its conversation gone.  Idle (an
\(:idle MINUTES)'s), not while something would be lost
\(`agent-workspace--monitor-held'): it waits for its next rest, said
\(\"not started again: its hand is raised\").  Nor one you hold, or in its
minute to look (holds.el): its chat stays.  Started, its restart in
the room says why (\"ada started again, fresh: 10m idle\"): its firing
:quiet.  Nothing to follow after: :settled.  A user error if its session
didn't start."
  (let* ((agent (plist-get event :agent))
         (name (agent-workspace-agent-name agent))
         (held (cond ((agent-workspace--hold-keeps-p agent) "it's held")
                     ((agent-workspace--look-until agent) "its step has just ended, and its chat is on screen")
                     ((eq (plist-get event :kind) 'idle) (agent-workspace--monitor-held agent event)))))
    (cond (held (list :did (concat "not started again: " held) :settled t))
          ((or (agent-workspace-restart agent (agent-workspace--monitor-why event))
               ;; bd asked first where its issue is: it starts once it's said.
               (eq (agent-workspace-agent-state agent) 'waking))
           (list :did (format "started %s again, fresh" name) :quiet t :settled t))
          (t (agent-workspace--monitor-wrong "%s didn't start again: %s" name
                                             (or (agent-workspace-agent-error agent) "its session didn't start"))))))

(defun agent-workspace--monitor-tell (project monitor text)
  "TEXT told you, of PROJECT's MONITOR.
By `agent-workspace-monitor-tell-functions', else the echo area."
  (let ((text (format "Monitor %s: %s" (plist-get monitor :name) text)))
    (unless (run-hook-with-args-until-success 'agent-workspace-monitor-tell-functions
                                              (agent-workspace--root project) text
                                              (agent-workspace--monitor-public project monitor))
      (message "%s" text))))

(defun agent-workspace--monitor-act (project monitor event)
  "MONITOR's :do done on EVENT in PROJECT: what it did, a plist.
:did, in words; :agents, those its message reached; :settled, nothing
to follow (its outcome done at once); :told, you were told instead (its
outcome told); :quiet, not said in the room; :error, why it failed.
Its error caught, said: its code's too."
  (condition-case err
      (pcase (plist-get monitor :do)
        (`(:send ,text . ,keys)
         (if (plist-get monitor :made-by)
             (agent-workspace--monitor-send-as project monitor text (plist-get keys :to) event)
           (agent-workspace--monitor-send project monitor text (plist-get keys :to) event)))
        (`(:workflow ,name . ,keys) (agent-workspace--monitor-workflow project name keys event))
        (`(:tell-user . ,text)
         (agent-workspace--monitor-tell project monitor (or (car text) (agent-workspace--monitor-event-text event)))
         (list :did "told you"))
        (`(:restart . ,_) (agent-workspace--monitor-restart event))
        (_ (agent-workspace--monitor-call project monitor event)))
    (error (list :error (error-message-string err)))))

;; ====== ITS FIRINGS AND THEIR OUTCOMES ======

(defun agent-workspace--monitor-fire (project monitor event now)
  "MONITOR fired on EVENT in PROJECT at NOW: its :do done, said in the room.
Not said when it was quiet (its function returned :quiet).  Its outcome
written in the crew's log: once the agents its message reached (else
EVENT's agent) moved, or its cooldown ended without; at once with none
to watch.  What its :do did, a plist (`agent-workspace--monitor-act')."
  (let* ((result (agent-workspace--monitor-act project monitor event))
         (failure (plist-get result :error))
         (agent (plist-get event :agent))
         ;; A temporary monitor's message isn't followed: it only says. Nor
         ;; is a restart: its agent's new session moves at once.
         (watched (and (not failure) (not (plist-get monitor :temporary)) (not (plist-get result :settled))
                       (or (plist-get result :agents) (and agent (list agent)))))
         (try (plist-get event :try))
         (firing (list :fired now :event event :try try :did (or (plist-get result :did) failure)
                       :did-whole (plist-get result :did-whole) :quiet (plist-get result :quiet)))
         (to (or agent (car (plist-get result :agents)))))
    (unless (plist-get result :quiet)
      (agent-workspace--monitor-say
       project monitor
       (concat (agent-workspace--monitor-event-text event) ": "
               (if failure (concat "failed: " failure) (plist-get result :did))
               (if (and try (> (plist-get monitor :tries) 1))
                   (format " (try %d of %d)" try (plist-get monitor :tries))
                 ""))
       :to (and to (agent-workspace-agent-name to))
       :level (and failure 'error)))
    (if watched
        (plist-put monitor :pending (append (plist-get monitor :pending)
                                            (mapcar (lambda (watch) (append (list :watch watch) firing)) watched)))
      (agent-workspace--monitor-settle project monitor firing
                                       (cond (failure 'failed) ((plist-get result :told) 'told) (t 'done))
                                       now failure))
    (when (plist-get monitor :once)
      (plist-put monitor :ended "it fired once"))
    (agent-workspace--monitor-changed project monitor)
    result))

(defun agent-workspace--monitor-moved-p (agent since)
  "Non-nil if AGENT moved after SINCE, a `float-time'.
A tool call, its state changed, a commit on its branch: stalls.el's
progress."
  (let ((progress (gethash agent agent-workspace--stalls-progress)))
    (or (and progress (> (plist-get progress :heard) since))
        (when-let* ((committed (agent-workspace--stalls-committed agent)))
          (> committed since)))))

(defun agent-workspace--monitor-settle (project monitor firing outcome now &optional error)
  "PROJECT's MONITOR's FIRING's OUTCOME known at NOW: in the crew's log.
It's MONITOR's last firing.  OUTCOME: `moved'; `still', no move within
its cooldown; `gone', its agent left the crew; `done', no agent to watch;
`failed' (ERROR, why); `told', you were; `unknown', its crew closed
first.  An agent's said in the room, unless FIRING was quiet."
  (let* ((agent (plist-get firing :watch))
         (event (plist-get firing :event))
         (name (cond (agent (agent-workspace-agent-name agent))
                     ((plist-get event :agent) (agent-workspace-agent-name (plist-get event :agent)))))
         (last (list :time (round (plist-get firing :fired)) :agent name :issue (plist-get event :issue)
                     :event (plist-get event :kind) :try (plist-get firing :try)
                     :did (plist-get firing :did) :did-whole (plist-get firing :did-whole)
                     :outcome outcome :error error :by-you (plist-get event :by-you))))
    (plist-put monitor :last last)
    (agent-workspace--log-open project)
    (agent-workspace--log-write
     project (append (list :kind 'monitor :monitor (plist-get monitor :name) :fired (plist-get last :time))
                     (cl-loop for key in '(:agent :issue :event :try :did :did-whole :outcome :error :by-you)
                              append (list key (plist-get last key)))))
    (when (and agent (memq outcome '(moved still gone)) (not (plist-get firing :quiet)))
      (agent-workspace--monitor-say
       project monitor
       (pcase outcome
         ('moved (format "%s moved, %s after" name (agent-workspace--pulse-duration (- now (plist-get firing :fired)))))
         ('still (format "%s didn't move in %s" name (agent-workspace--monitor-minutes-text (plist-get monitor :cooldown))))
         ('gone (format "%s left the crew" name)))
       :to name :level (and (eq outcome 'still) 'warning)))
    (agent-workspace--monitor-changed project monitor)))

(defun agent-workspace--monitor-settle-pending (project monitor now)
  "PROJECT's MONITOR's firings waiting for their outcome, known by NOW.
Settled: their agent moved since, or its cooldown ended without, or it
left the crew."
  (let ((cooldown (* 60 (plist-get monitor :cooldown))))
    (plist-put monitor :pending
               (seq-remove
                (lambda (firing)
                  (let ((agent (plist-get firing :watch)))
                    (when-let* ((outcome (cond ((not (memq agent (agent-workspace-agents project))) 'gone)
                                               ((agent-workspace--monitor-moved-p agent (plist-get firing :fired)) 'moved)
                                               ((>= now (+ (plist-get firing :fired) cooldown)) 'still))))
                      (agent-workspace--monitor-settle project monitor firing outcome now)
                      t)))
                (plist-get monitor :pending)))))

(defun agent-workspace--monitor-then (project monitor event tries now)
  "PROJECT's MONITOR's :then after its last of TRIES on EVENT, at NOW.
You're told."
  (let* ((agent (plist-get event :agent))
         (text (or (cadr (plist-get monitor :then))
                   (format "%s, after %d %s" (agent-workspace--monitor-event-text event)
                           tries (if (= tries 1) "try" "tries")))))
    (agent-workspace--monitor-tell project monitor text)
    (agent-workspace--monitor-say project monitor (concat "told you: " text)
                                  :to (and agent (agent-workspace-agent-name agent)) :level 'warning)
    (agent-workspace--monitor-settle project monitor (list :fired now :event event :did "told you") 'told now)))

(defun agent-workspace--monitor-events (project monitor now)
  "MONITOR's event tried at NOW, for each of PROJECT's agents it's on.
Or once, a check's or an issue's.  At most its :tries times, its
:cooldown apart; after the last, its :then, once.  You told instead (no
agent of the role it sends to), it's done with that event: no more
tries, no :then.  An agent it's no longer on is forgotten: tried anew
next time.  An event :held lasts, untried (its episode :held too).
Ended (:once, fired), it tries no more."
  (let ((cooldown (* 60 (plist-get monitor :cooldown)))
        (episodes nil))
    (pcase-dolist (`(,key . ,event) (agent-workspace--monitor-occurring project monitor now))
      (unless (plist-get monitor :ended)
        (let* ((episode (or (cdr (assq key (plist-get monitor :episodes)))
                            (list :tries 0 :last nil :told nil)))
               (tries (plist-get episode :tries))
               (last (plist-get episode :last)))
          (when (and (not (plist-get event :held))
                     (or (null last) (>= now (+ last cooldown))))
            (cond ((< tries (plist-get monitor :tries))
                   (setq episode
                         (if (plist-get (agent-workspace--monitor-fire project monitor
                                                                       (append event (list :try (1+ tries))) now)
                                        :told)
                             (list :tries (plist-get monitor :tries) :last now :told t)
                           (list :tries (1+ tries) :last now :told nil))))
                  ((and (plist-get monitor :then) (not (plist-get episode :told))
                        (not (seq-some (lambda (firing) (eq (plist-get firing :watch) key))
                                       (plist-get monitor :pending))))
                   (setq episode (list :tries tries :last last :told t))
                   (agent-workspace--monitor-then project monitor event tries now))))
          (push (cons key (list :tries (plist-get episode :tries) :last (plist-get episode :last)
                                :told (plist-get episode :told) :held (plist-get event :held)))
                episodes))))
    (plist-put monitor :episodes (nreverse episodes))))

(defun agent-workspace--monitor-schedule-event (when)
  "The event a schedule WHEN (a monitor's :when) fires on, a plist.
\(:every 60): (:kind every :minutes 60)."
  (pcase when
    (`(:every ,minutes) (list :kind 'every :minutes minutes))
    (`(:daily ,at) (list :kind 'daily :at at))))

(defun agent-workspace--monitor-scheduled (project monitor now)
  "PROJECT's MONITOR's schedule at NOW: fired if it's due, its next set.
Its crew paused: only its next, that one never fired."
  (when-let* ((due (plist-get monitor :due))
              ((>= now due)))
    (plist-put monitor :due (agent-workspace--monitor-due monitor due now))
    (unless (agent-workspace-paused-p project)
      (agent-workspace--monitor-fire project monitor
                                     (agent-workspace--monitor-schedule-event (plist-get monitor :when))
                                     now))))

(defun agent-workspace--monitor-fire-now (project monitor now)
  "PROJECT's MONITOR fired at NOW by you, as its :when would: how many times.
A schedule once, its next firing as it was.  A crew event for each agent
it's on now (not one :held: a leftover's agent at work on the last ask),
its tries left as they were, its cooldown from NOW: its own next try not
at once after.  A user error if it isn't on, no agent is in its event, or
the crew is paused."
  (when (agent-workspace-paused-p project)
    (user-error "The crew is paused, and no monitor fires until Resume"))
  (agent-workspace--monitor-update project monitor now)
  (let ((name (plist-get monitor :name))
        (when (plist-get monitor :when)))
    (pcase (plist-get monitor :status)
      ('paused (user-error "Monitor %s is paused: resume it first" name))
      ('off (user-error "Monitor %s is off: %s" name (plist-get monitor :why)))
      ((or 'untrusted 'refused) (user-error "Monitor %s doesn't run: %s" name (plist-get monitor :why))))
    (let ((events (if (agent-workspace--monitor-schedule-p when)
                      (list (cons nil (agent-workspace--monitor-schedule-event when)))
                    (seq-remove (lambda (pair) (plist-get (cdr pair) :held))
                                (agent-workspace--monitor-occurring project monitor now))))
          (fired 0))
      (unless events
        (user-error "Monitor %s: %s, nothing to run it on" name
                    (pcase when
                      (`(:stalled ,n) (format "no agent has stalled for %s" (agent-workspace--monitor-minutes-text n)))
                      (`(:hand ,n) (format "no agent's hand has been raised for %s"
                                           (agent-workspace--monitor-minutes-text n)))
                      (`(:agent-rest ,agent) (format "%s isn't at rest" agent))
                      (`(:idle ,n . ,_) (format "no agent has been idle for %s" (agent-workspace--monitor-minutes-text n)))
                      (`(:leftover ,n) (format "no looping agent has waited %s on its leftover work"
                                               (agent-workspace--monitor-minutes-text n)))
                      (`(:issue-closed ,id) (format "%s isn't closed, as last seen" id))
                      (`(:check . ,_) "its check hasn't passed, as last run")
                      (_ "no agent is stuck"))))
      (pcase-dolist (`(,key . ,event) events)
        (unless (plist-get monitor :ended)
          (cl-incf fired)
          (when key
            (let ((episode (cdr (assq key (plist-get monitor :episodes)))))
              (plist-put monitor :episodes
                         (cons (cons key (list :tries (or (plist-get episode :tries) 0) :last now
                                               :told (plist-get episode :told)))
                               (seq-remove (lambda (pair) (eq (car pair) key)) (plist-get monitor :episodes))))))
          (agent-workspace--monitor-fire project monitor (append event (list :by-you t)) now)))
      (agent-workspace--monitors-end project)
      (agent-workspace--monitors-schedule project now)
      fired)))

;; ====== LOOKING AT THEM ======

(defun agent-workspace--monitors-state (project)
  "PROJECT's crew's monitors (see `agent-workspace--monitors'), nil if not open."
  (gethash (agent-workspace--root project) agent-workspace--monitors))

(defun agent-workspace--monitors-run (project &optional now)
  "PROJECT's monitors looked at, at NOW (a `float-time', default now).
Their statuses worked out again (a project trusted or forgotten since),
their outcomes known settled, their schedules due fired, their events
tried; then their next look set.  Their crew paused: none fired, no
event tried, no check run."
  (let ((now (or now (float-time))))
    (when-let* ((state (agent-workspace--monitors-state project)))
      (dolist (monitor (plist-get state :monitors))
        (agent-workspace--monitor-update project monitor now)
        (agent-workspace--monitor-settle-pending project monitor now)
        (when-let* ((until (plist-get monitor :until))
                    ((>= now until))
                    ((not (plist-get monitor :ended))))
          (plist-put monitor :ended (format "its time is up (%s)" (agent-workspace--monitor-clock until now))))
        (when (and (eq (plist-get monitor :status) 'on) (not (plist-get monitor :ended)))
          (cond ((agent-workspace--monitor-schedule-p (plist-get monitor :when))
                 (agent-workspace--monitor-scheduled project monitor now))
                ((agent-workspace-paused-p project))
                (t (when (agent-workspace--monitor-checked-p (plist-get monitor :when))
                     (agent-workspace--monitor-check project monitor now))
                   (agent-workspace--monitor-events project monitor now)))))
      (agent-workspace--monitors-end project)
      (agent-workspace--monitors-schedule project now))))

(defun agent-workspace--monitor-next (project monitor now)
  "When PROJECT's MONITOR needs a look next, by NOW: a `float-time', or nil.
Its schedule due, an event's next try or its :then, a firing's cooldown
over, an agent becoming stalled (a stall a minute longer), a hand raised
long enough, an agent idle long enough, a looping agent waiting long
enough on its leftover work (each wait: a try's turn and a wait after
it).  Its crew paused: no event's."
  (let ((cooldown (* 60 (plist-get monitor :cooldown)))
        (times nil))
    (dolist (firing (plist-get monitor :pending))
      (push (+ (plist-get firing :fired) cooldown) times))
    (push (plist-get monitor :until) times)
    (when (eq (plist-get monitor :status) 'on)
      (push (plist-get monitor :due) times))
    (when (and (eq (plist-get monitor :status) 'on) (not (agent-workspace-paused-p project)))
      (push (agent-workspace--monitor-next-try monitor) times)
      (when (agent-workspace--monitor-checked-p (plist-get monitor :when))
        (let ((check (plist-get monitor :check)))
          (unless (process-live-p (plist-get check :process))
            (push (or (plist-get check :due) now) times))))
      (pcase (plist-get monitor :when)
        (`(:stalled ,minutes)
         (when-let* ((in (let ((agent-workspace-stall-minutes minutes))
                           (agent-workspace--stalls-next (agent-workspace-agents project) now))))
           (push (+ now in) times)))
        (`(:hand ,minutes)
         (dolist (agent (agent-workspace-agents project))
           (when (and (eq (agent-workspace-agent-state agent) 'hand)
                      (not (assq agent (plist-get monitor :episodes))))
             (push (+ (agent-workspace--monitor-hand-since agent now) (* 60 minutes)) times))))
        (`(:idle ,minutes . ,keys)
         (dolist (agent (agent-workspace-agents project))
           (when-let* (((agent-workspace--monitor-agent-p agent (plist-get keys :agents)))
                       ((not (assq agent (plist-get monitor :episodes))))
                       (since (agent-workspace--monitor-idle-since agent)))
             (push (+ since (* 60 minutes)) times))))
        (`(:leftover ,minutes)
         ;; Long enough already, its event begun: its cooldown's next try.
         (dolist (agent (agent-workspace-agents project))
           (when-let* (((agent-workspace-loop-p agent))
                       ((not (agent-workspace-agent-issue agent)))
                       (since (agent-workspace--background-since agent))
                       (at (+ since (* 60 minutes)))
                       ((or (> at now) (not (assq agent (plist-get monitor :episodes))))))
             (push at times))))))
    (when-let* ((times (delq nil times)))
      (apply #'min times))))

(defun agent-workspace--monitors-schedule (project now)
  "PROJECT's monitors' next look set, by NOW: when the first needs one."
  (when-let* ((state (agent-workspace--monitors-state project)))
    (when (timerp (plist-get state :timer))
      (cancel-timer (plist-get state :timer)))
    (let* ((root (agent-workspace--root project))
           (times (delq nil (mapcar (lambda (monitor) (agent-workspace--monitor-next root monitor now))
                                    (plist-get state :monitors)))))
      (plist-put state :timer (and times (run-at-time (max 1 (- (apply #'min times) now)) nil
                                                      #'agent-workspace--monitors-run root))))))

;; ====== ITS CHECKS ======

(defun agent-workspace--monitor-issue-closed-p (text)
  "Non-nil if TEXT, bd show ID --json's output, says the issue is closed."
  (let* ((read (condition-case nil
                   (json-parse-string text :object-type 'alist :array-type 'list
                                      :null-object nil :false-object nil)
                 (json-error nil)))
         ;; A list of issues, or one.
         (issue (if (and (consp read) (consp (car read)) (consp (caar read))) (car read) read)))
    (and (consp issue) (equal (alist-get 'status issue) "closed"))))

(defun agent-workspace--monitor-check (project monitor now)
  "PROJECT's MONITOR's check run at NOW if it's due, not waited for.
\(:check COMMAND), passing when it exits 0; (:issue-closed ID), bd show
ID, passing when the issue is closed.  Its :check keeps its last result
\(:passed, :at) and its next run (:due, :every minutes after this one
ends); its crew's monitors look again once it ends."
  (let ((check (plist-get monitor :check)))
    (when (and (not (process-live-p (plist-get check :process)))
               (or (null (plist-get check :due)) (>= now (plist-get check :due))))
      (let* ((root (agent-workspace--root project))
             (name (plist-get monitor :name))
             (when (plist-get monitor :when))
             (issue (and (eq (car when) :issue-closed) (cadr when)))
             (minutes (if issue
                          agent-workspace--monitor-issue-minutes
                        (or (plist-get (cddr when) :every) agent-workspace--monitor-check-minutes)))
             (run (list 'run))
             (done (lambda (status text _errors)
                     (when-let* ((current (agent-workspace--monitor-get root name))
                                 ((eq (plist-get (plist-get current :check) :run) run)))
                       (plist-put current :check
                                  (list :run nil :process nil :at (float-time)
                                        :due (+ (float-time) (* 60 minutes))
                                        :passed (if issue
                                                    (and (eql status 0) (agent-workspace--monitor-issue-closed-p text))
                                                  (eql status 0))))
                       (agent-workspace--monitors-soon root)))))
        (plist-put monitor :check (list :run run :process nil :due nil :passed (plist-get check :passed)
                                        :at (plist-get check :at)))
        (condition-case err
            (plist-put (plist-get monitor :check) :process
                       (agent-workspace--monitor-process root name (if issue
                                                                         (agent-workspace--bd-command
                                                                          (list "show" issue "--json"))
                                                                       (cadr when))
                                                         agent-workspace--monitor-run-timeout done))
          (file-error
           (message "Agent workspace: monitor %s: its check didn't start: %s" name (error-message-string err))
           (plist-put monitor :check (list :run nil :process nil :at now :due (+ now (* 60 minutes)) :passed nil))))))))

;; ====== ITS END ======

(defun agent-workspace--monitor-drop (project monitor said)
  "PROJECT's temporary MONITOR gone: out of its crew's, its file deleted.
SAID in the room (\"ended: it fired once\", \"removed by ada\"), and
to `agent-workspace-monitor-functions' as removed, with :ended SAID."
  (let ((root (agent-workspace--root project))
        (name (plist-get monitor :name)))
    (when-let* ((state (agent-workspace--monitors-state root)))
      (plist-put state :monitors (delq monitor (plist-get state :monitors))))
    (when-let* ((process (plist-get (plist-get monitor :check) :process))
                ((process-live-p process)))
      (delete-process process))
    (when (member name (agent-workspace--monitors-paused root))
      (puthash root (remove name (agent-workspace--monitors-paused root)) agent-workspace--monitors-paused)
      (when (fboundp 'agent-workspace--crew-save-soon)
        (agent-workspace--crew-save-soon root)))
    (when (file-exists-p (plist-get monitor :file))
      (delete-file (plist-get monitor :file)))
    (agent-workspace--monitor-say root monitor said)
    (agent-workspace--run-hook agent-workspace--monitor-handlers 'agent-workspace-monitor-functions root
                               (plist-put (plist-put (agent-workspace--monitor-public root monitor)
                                                     :status 'removed)
                                          :ended said))))

(defun agent-workspace--monitors-end (project)
  "PROJECT's temporary monitors that ended (their :ended) gone.
Their files deleted, each said in the room (see
`agent-workspace--monitor-drop')."
  (when-let* ((state (agent-workspace--monitors-state project)))
    (dolist (monitor (seq-filter (lambda (monitor) (plist-get monitor :ended)) (plist-get state :monitors)))
      (agent-workspace--monitor-drop project monitor (concat "ended: " (plist-get monitor :ended))))))

(defun agent-workspace--monitors-soon (project)
  "PROJECT's monitors looked at in a moment (a burst of changes: once)."
  (when-let* ((state (agent-workspace--monitors-state project))
              ((not (timerp (plist-get state :soon)))))
    (let ((root (agent-workspace--root project)))
      (plist-put state :soon (run-at-time 0 nil (lambda ()
                                                  (when-let* ((state (agent-workspace--monitors-state root)))
                                                    (plist-put state :soon nil)
                                                    (agent-workspace--monitors-run root))))))))

(defun agent-workspace--monitors-statuses (project &optional now)
  "PROJECT's monitors' statuses worked out again at NOW: each change told."
  (when-let* ((state (agent-workspace--monitors-state project)))
    (let ((now (or now (float-time))))
      (dolist (monitor (plist-get state :monitors))
        (agent-workspace--monitor-update project monitor now))
      (agent-workspace--monitors-schedule project now))))

;; ====== READING THEM ======

(defun agent-workspace--monitors-read (project &optional now)
  "PROJECT's monitors read again from their files, at NOW.
The starters, its folder's, your local ones
\(`agent-workspace--monitors-built').  A new one in, one gone out (said
to `agent-workspace-monitor-functions' as removed), one changed read
anew: what it did kept, the events it was trying forgotten.  Each change
told.  A file added or removed meanwhile, before it was watched: read
again in a moment."
  (when-let* ((state (agent-workspace--monitors-state project)))
    (let* ((root (agent-workspace--root project))
           (files (agent-workspace--monitors-watched root))
           (now (or now (float-time)))
           (old (plist-get state :monitors))
           (new (mapcar
                 (lambda (monitor)
                   (let ((was (seq-find (lambda (m) (equal (plist-get m :name) (plist-get monitor :name))) old)))
                     (if (not was)
                         (plist-put monitor :last (agent-workspace--monitor-logged root (plist-get monitor :name)))
                       (dolist (key '(:status :why :pending :last))
                         (plist-put monitor key (plist-get was key)))
                       (when (equal (plist-get was :hash) (plist-get monitor :hash))
                         (dolist (key '(:due :episodes :function :check))
                           (plist-put monitor key (plist-get was key)))))
                     monitor))
                 (agent-workspace--monitors-built root))))
      (plist-put state :monitors new)
      (dolist (gone old)
        (unless (seq-find (lambda (m) (equal (plist-get m :name) (plist-get gone :name))) new)
          (agent-workspace--run-hook agent-workspace--monitor-handlers 'agent-workspace-monitor-functions root
                                     (plist-put (agent-workspace--monitor-public root gone) :status 'removed))))
      (dolist (monitor new)
        (let ((was (seq-find (lambda (m) (equal (plist-get m :name) (plist-get monitor :name))) old))
              (status (plist-get monitor :status)))
          (agent-workspace--monitor-update root monitor now)
          ;; Changed, its status as it was: told all the same.
          (when (and was (eq status (plist-get monitor :status))
                     (not (equal (plist-get was :hash) (plist-get monitor :hash))))
            (agent-workspace--monitor-changed root monitor))))
      (agent-workspace--monitors-watch root)
      (unless (equal files (agent-workspace--monitors-watched root))
        (agent-workspace--monitors-changed root))
      (agent-workspace--monitors-schedule root now))))

(defun agent-workspace--monitor-entry-firing (entry)
  "ENTRY, a monitor's of the crew's log, as its firing: its :last's plist.
:time, :agent, :issue, :event, :try, :did, :did-whole (none in a firing
logged before it was kept), :outcome, :error, :by-you; its event and
outcome symbols, as read back from the log's file too."
  (list :time (plist-get entry :fired) :agent (plist-get entry :agent) :issue (plist-get entry :issue)
        :event (and (plist-get entry :event) (intern (format "%s" (plist-get entry :event))))
        :try (plist-get entry :try) :did (plist-get entry :did) :did-whole (plist-get entry :did-whole)
        :outcome (and (plist-get entry :outcome) (intern (format "%s" (plist-get entry :outcome))))
        :error (plist-get entry :error) :by-you (and (plist-get entry :by-you) t)))

(defun agent-workspace--monitor-logged (project name)
  "PROJECT's monitor NAME's last firing as its crew's log has it, or nil."
  (when-let* ((entry (seq-find (lambda (entry) (and (eq (plist-get entry :kind) 'monitor)
                                                    (equal (plist-get entry :monitor) name)))
                               (agent-workspace-log-entries project))))
    (agent-workspace--monitor-entry-firing entry)))

(defun agent-workspace--monitors-log-read (project)
  "PROJECT's crew's log read whole: each monitor's last firing its newest there.
Its monitors are read as its crew opens, the log read then only in part
\(a slice at a time, `agent-workspace--log-read'): their last firings
none, or older ones.  Each whose newest firing in the log is newer gets
it, said to `agent-workspace-monitor-functions'.  One that fired since
keeps its own: its firing is in the log too, no newer."
  (when-let* ((state (agent-workspace--monitors-state project)))
    (let ((root (agent-workspace--root project)))
      (dolist (monitor (plist-get state :monitors))
        (when-let* ((logged (agent-workspace--monitor-logged root (plist-get monitor :name)))
                    ((> (or (plist-get logged :time) 0)
                        (or (plist-get (plist-get monitor :last) :time) 0))))
          (plist-put monitor :last logged)
          (agent-workspace--monitor-changed root monitor))))))

(defun agent-workspace--monitors-changed (project)
  "PROJECT's monitors' files changed, its own or the starters: read again.
In a moment (a burst: once)."
  (when-let* ((state (agent-workspace--monitors-state project))
              ((not (timerp (plist-get state :reread)))))
    (let ((root (agent-workspace--root project)))
      (plist-put state :reread (run-at-time 0.5 nil (lambda ()
                                                      (when-let* ((state (agent-workspace--monitors-state root)))
                                                        (plist-put state :reread nil)
                                                        (agent-workspace--monitors-read root))))))))

(defun agent-workspace--monitors-watch-event (project watch event)
  "EVENT of WATCH, one of PROJECT's monitors' (DESCRIPTOR . FILE): read again.
WATCH ended (its file removed or replaced): forgotten at once, as its
descriptor, a number with kqueue, is then given to the next watch made,
another crew's maybe.  One ended by us, forgotten already: nothing."
  (when-let* ((state (agent-workspace--monitors-state project)))
    (if (not (eq (nth 1 event) 'stopped))
        (agent-workspace--monitors-changed project)
      (when (memq watch (plist-get state :watches))
        (plist-put state :watches (delq watch (plist-get state :watches)))
        (agent-workspace--monitors-changed project)))))

(defun agent-workspace--monitor-folder-there (folder)
  "FOLDER, or the nearest folder above it that's there; nil if none is."
  (let ((folder (directory-file-name (expand-file-name folder)))
        (above nil))
    (while (and folder (not (file-directory-p folder)))
      (setq above (directory-file-name (file-name-directory folder))
            folder (unless (equal above folder) above)))
    folder))

(defun agent-workspace--monitors-watched (project)
  "What's watched for PROJECT's monitors: folders, the starters' too, and files.
Without its own folder, the one it would be in, for it to be made.  Its
temporary monitors' folder only once it's there: the one above it holds
the crew's logs, written all the time; `agent-workspace-monitor-add'
reads them again as it makes it.  The starters' where they really are:
a package manager may install links to them, and an edit is then seen
only at the link's target.  Their folder gone, the nearest one above it
that's there, for it to be made again: a package manager rebuilding the
package deletes all of the package's folder first."
  (let* ((root (agent-workspace--root project))
         (folder (directory-file-name (agent-workspace--monitors-folder root)))
         (above (directory-file-name (file-name-directory folder)))
         (local (directory-file-name (agent-workspace--monitors-local-folder root))))
    (append (cond ((file-directory-p folder) (list folder))
                  ((file-directory-p above) (list above)))
            (and (file-directory-p local) (list local))
            (agent-workspace--monitor-files root)
            (when-let* ((starters agent-workspace-starter-monitors-directory)
                        (there (agent-workspace--monitor-folder-there starters)))
              (mapcar #'file-truename (cons there (agent-workspace--monitor-starter-files)))))))

(defun agent-workspace--monitors-watch (project)
  "PROJECT's monitors' folders and files watched, those no longer there not.
Which, `agent-workspace--monitors-watched' says."
  (when-let* ((state (agent-workspace--monitors-state project)))
    (let* ((root (agent-workspace--root project))
           (wanted (agent-workspace--monitors-watched root))
           (watches nil))
      (dolist (watch (plist-get state :watches))
        (if (and (member (cdr watch) wanted) (file-notify-valid-p (car watch)))
            (push watch watches)
          (condition-case nil (file-notify-rm-watch (car watch)) (error nil))))
      (dolist (file wanted)
        (unless (rassoc file watches)
          (let ((watch (cons nil file)))
            (when-let* ((descriptor (condition-case nil
                                        (file-notify-add-watch
                                         file '(change)
                                         (lambda (event) (agent-workspace--monitors-watch-event root watch event)))
                                      (file-notify-error nil))))
              (setcar watch descriptor)
              (push watch watches)))))
      (plist-put state :watches watches))))

;; ====== THE CREW OPEN ======

(defun agent-workspace--monitors-start (project)
  "PROJECT's crew's monitors started, if they weren't: read, watched, looked at."
  (let ((root (agent-workspace--root project)))
    (unless (gethash root agent-workspace--monitors)
      (puthash root (list :monitors nil :timer nil :soon nil :reread nil :watches nil :starters nil
                          :processes nil)
               agent-workspace--monitors)
      (agent-workspace--monitors-read root)
      (agent-workspace--monitors-soon root))))

(defun agent-workspace--monitors-stop (project)
  "PROJECT's crew's monitors stopped: their timers, watches and commands.
The outcomes not known yet written as unknown."
  (when-let* ((root (agent-workspace--root project))
              (state (gethash root agent-workspace--monitors)))
    (remhash root agent-workspace--monitors)
    (dolist (key '(:timer :soon :reread))
      (when (timerp (plist-get state key))
        (cancel-timer (plist-get state key))))
    (dolist (watch (plist-get state :watches))
      (condition-case nil (file-notify-rm-watch (car watch)) (error nil)))
    (dolist (process (plist-get state :processes))
      (when (process-live-p process)
        (delete-process process)))
    (let ((now (float-time)))
      (dolist (monitor (plist-get state :monitors))
        (dolist (firing (plist-get monitor :pending))
          (agent-workspace--monitor-settle root monitor firing 'unknown now))))))

(defun agent-workspace--monitors-changed-h (agent what)
  "AGENT's WHAT changed: its crew's monitors started as it opens.
An agent made, a session started; an agent gone from it, they look.  In
`agent-workspace-change-functions'."
  (pcase what
    ((or 'created 'session) (agent-workspace--monitors-start (agent-workspace-agent-project agent)))
    ('forgotten (agent-workspace--monitors-soon (agent-workspace-agent-project agent)))))

(defun agent-workspace--monitors-state-h (agent old new)
  "AGENT's state changed from OLD to NEW: its hand's time kept.
Its crew's monitors look in a moment.  In
`agent-workspace-state-change-functions'."
  (cond ((and (eq new 'hand) (not (eq old 'hand)))
         (puthash agent (float-time) agent-workspace--monitor-hands))
        ((not (eq new 'hand))
         (remhash agent agent-workspace--monitor-hands)))
  (agent-workspace--monitors-soon (agent-workspace-agent-project agent)))

(defun agent-workspace--monitors-closing-h (project)
  "PROJECT's crew closing: its monitors stopped.
In `agent-workspace-closing-functions'."
  (agent-workspace--monitors-stop project))

(defun agent-workspace--monitors-load (project crew)
  "PROJECT's paused monitors as CREW (its crew.json, as read) says.
Their statuses worked out again, if its crew is open."
  (puthash (agent-workspace--root project) (plist-get crew :paused-monitors) agent-workspace--monitors-paused)
  (agent-workspace--monitors-statuses project))

;; ====== FROM OUTSIDE ======

(defun agent-workspace-monitors (&optional project)
  "PROJECT's monitors (default: the current project's), their statuses.

PROJECT's monitors (default: the current project's), their statuses,
plists: :name, :file (the last of its files), :project; :origin, where
that file is (starter, project or local); :layers, its files in order
\(:origin, :file, :how: nil the first, `replaces', `extends' with :keys
those it changes, or `off'); :origin-text, in words (\"starter, :when
changed by project\"); :off, the file that turned it off, or nil;
:status, on, off, paused, untrusted or refused, and :why when it isn't
on; :trusted, :paused; :when, :do (its form, or `function'), :tries,
:cooldown, :then as its files make them, and :when-text (\"stalled
20m\"), :do-text (\"send: You've shown...\"); :last, its last firing
\(:time, :agent, :issue, :event, :try, :did, :did-whole, the message it
sent whole, when :did cuts it; :outcome: moved, still, gone, done,
failed, told, unknown; :error), nil if none; :next, when it next fires
\(a `float-time': its schedule, or the next try of an event), nil if not
known; :warnings.  Its crew not open: as their files are now."
  (let* ((project (or project (agent-workspace-project) (user-error "Not in a project")))
         (root (agent-workspace--root project)))
    (if-let* ((state (agent-workspace--monitors-state root)))
        (mapcar (lambda (monitor) (agent-workspace--monitor-public root monitor)) (plist-get state :monitors))
      (mapcar (lambda (monitor)
                (pcase-let ((`(,status . ,why) (agent-workspace--monitor-status-now root monitor)))
                  (plist-put monitor :status status)
                  (plist-put monitor :why why))
                (plist-put monitor :last (agent-workspace--monitor-logged root (plist-get monitor :name)))
                (agent-workspace--monitor-public root monitor))
              (agent-workspace--monitors-built root)))))

(defun agent-workspace--monitor-get (project name)
  "PROJECT's monitor NAME as its crew has it, or nil."
  (seq-find (lambda (monitor) (equal (plist-get monitor :name) name))
            (plist-get (agent-workspace--monitors-state project) :monitors)))

(defun agent-workspace--monitor-named (project name)
  "PROJECT's monitor NAME as its files make it now, read anew.
As `agent-workspace--monitor-build' gives it.  A user error naming its
monitors if none."
  (let ((sources (agent-workspace--monitor-sources project)))
    (if-let* ((layers (cdr (assoc name sources))))
        (agent-workspace--monitor-build name layers)
      (user-error "No monitor %s%s" name
                  (if sources (format ": %s" (mapconcat #'car sources ", ")) "")))))

(defun agent-workspace--monitor-file (project name)
  "PROJECT's monitor NAME's file: the last of its files, the one that decides.
A starter's, the project's own, your local one or a temporary one's.  A
user error naming its monitors if none."
  (plist-get (agent-workspace--monitor-named project name) :file))

(defun agent-workspace--monitor-read-name (prompt project predicate)
  "A monitor of PROJECT, its name, read with PROMPT.
Among those PREDICATE (given its status) takes."
  (let ((names (cl-loop for monitor in (agent-workspace-monitors project)
                        when (funcall predicate monitor) collect (plist-get monitor :name))))
    (unless names (user-error "No monitor for that"))
    (completing-read prompt names nil t)))

(defun agent-workspace--monitors-set-paused (project names paused)
  "PROJECT's monitors NAMES PAUSED (non-nil) or resumed, all at once.

PROJECT's monitors NAMES paused (PAUSED non-nil) or resumed, all at
once: those already so left as they are; the others kept in its
crew.json, written once, each said in its room (\"paused\",
\"resumed\"), their statuses worked out again once, after all of them
\(each change told once, its pane drawn again once).  Those it changed,
their names: (\"stuck-on-issue\" \"standup\"); nil if none."
  (let* ((root (agent-workspace--root project))
         (was (agent-workspace--monitors-paused root))
         (changed (seq-remove (lambda (name) (eq (and (member name was) t) (and paused t)))
                              (seq-uniq names))))
    (when changed
      (puthash root (if paused (append was changed) (seq-difference was changed)) agent-workspace--monitors-paused)
      (when (fboundp 'agent-workspace--crew-save-soon)
        (agent-workspace--crew-save-soon root))
      (dolist (name changed)
        (when-let* ((monitor (agent-workspace--monitor-get root name)))
          (agent-workspace--monitor-say root monitor (if paused "paused" "resumed"))))
      (agent-workspace--monitors-statuses root))
    changed))

(defun agent-workspace--monitor-set-paused (project name paused)
  "PROJECT's monitor NAME PAUSED (non-nil) or resumed, kept in crew.json."
  (agent-workspace--monitor-file project name)
  (agent-workspace--monitors-set-paused project (list name) paused))

(defun agent-workspace-monitor-pause (project name)
  "Pause PROJECT's monitor NAME: it fires nothing until resumed.
It stays paused after Emacs restarts (crew.json keeps it).  Interactively,
the current project's, those not paused to pick from."
  (interactive (let ((project (or (agent-workspace-project) (user-error "Not in a project"))))
                 (list project (agent-workspace--monitor-read-name
                                "Pause the monitor: " project (lambda (m) (not (plist-get m :paused)))))))
  (agent-workspace--monitor-set-paused project name t))

(defun agent-workspace-monitor-resume (project name)
  "Resume PROJECT's paused monitor NAME: it fires again.
Interactively, the current project's paused ones to pick from."
  (interactive (let ((project (or (agent-workspace-project) (user-error "Not in a project"))))
                 (list project (agent-workspace--monitor-read-name
                                "Resume the monitor: " project (lambda (m) (plist-get m :paused))))))
  (agent-workspace--monitor-set-paused project name nil))

(defun agent-workspace--monitors-with-status (project status)
  "PROJECT's monitors whose status is STATUS (on, paused...), their names."
  (cl-loop for monitor in (agent-workspace-monitors project)
           when (eq (plist-get monitor :status) status)
           collect (plist-get monitor :name)))

(defun agent-workspace--monitors-all-said (names paused)
  "NAMES, the monitors just PAUSED (non-nil) or resumed, said in the echo area.
\"Paused 2 monitors: stuck-on-issue, standup\"; none, \"No monitor is on: none
paused\" (\"No monitor is paused: none resumed\")."
  (message "%s" (cond (names (format "%s %d %s: %s" (if paused "Paused" "Resumed") (length names)
                                     (if (cdr names) "monitors" "monitor") (string-join names ", ")))
                      (paused "No monitor is on: none paused")
                      (t "No monitor is paused: none resumed"))))

(defun agent-workspace-monitors-pause-all (&optional project)
  "Pause every monitor of PROJECT that's on (default: the current project's).

Pause every monitor of PROJECT that's on (default: the current
project's), as `agent-workspace-monitor-pause' pauses one: each fires
nothing until resumed, and stays paused after Emacs restarts (crew.json
keeps them, written once for all).  Those off, already paused, not
trusted or refused are left as they are.  The names of those it paused:
\(\"stuck-on-issue\" \"standup\"); nil if none was on."
  (interactive)
  (let* ((project (or project (agent-workspace-project) (user-error "Not in a project")))
         (names (agent-workspace--monitors-set-paused
                 project (agent-workspace--monitors-with-status project 'on) t)))
    (when (called-interactively-p 'any)
      (agent-workspace--monitors-all-said names t))
    names))

(defun agent-workspace-monitors-resume-all (&optional project)
  "Resume every paused monitor of PROJECT (default: the current project's).

Resume every paused monitor of PROJECT (default: the current project's),
as `agent-workspace-monitor-resume' resumes one: each fires again
\(crew.json written once for all).  One paused that's since been turned
off or refused stays paused, as it is.  The names of those it resumed:
\(\"stuck-on-issue\" \"standup\"); nil if none was paused."
  (interactive)
  (let* ((project (or project (agent-workspace-project) (user-error "Not in a project")))
         (names (agent-workspace--monitors-set-paused
                 project (agent-workspace--monitors-with-status project 'paused) nil)))
    (when (called-interactively-p 'any)
      (agent-workspace--monitors-all-said names nil))
    names))

(defun agent-workspace-monitor-fire (project name)
  "Fire PROJECT's monitor NAME now, as its :when would, whenever it's due.

Fire PROJECT's monitor NAME now, as its :when would, whenever it's due:
a schedule's :do done once, its next firing as it was; a crew event's
for each agent it's on now, its tries left as they were, its next try a
cooldown from now.  Said in the room as run by you, written in the
crew's log with its outcome.  How many times it fired.  A user error if
it isn't on (paused, not trusted, refused), no agent is in its event, or
its crew isn't open.  Interactively, the current project's monitors on
to pick from; in the monitors' pane, x."
  (interactive (let ((project (or (agent-workspace-project) (user-error "Not in a project"))))
                 (list project (agent-workspace--monitor-read-name
                                "Fire the monitor now: " project (lambda (m) (eq (plist-get m :status) 'on))))))
  (let ((root (agent-workspace--root project)))
    (agent-workspace--monitor-file root name)
    (agent-workspace--monitor-fire-now
     root (or (agent-workspace--monitor-get root name)
              (user-error "Its crew isn't open: its monitors run while it is"))
     (float-time))))

(defun agent-workspace-trust-monitor (project name)
  "Let PROJECT's monitor NAME run, as Agent UI's dashboards are let run.

Let PROJECT's monitor NAME run, as Agent UI's dashboards are let run.
Asked: run it (its files as they are, those not let run yet, remembered
until one changes: a project's file replacing or changing a starter, say;
a starter's runs, the package's own), trust the project (all of its
code, its dashboards and workflows too, confirmed with a yes typed),
view its files first, or not now.  Interactively, the current project's
monitors not trusted to pick from."
  (interactive (let ((project (or (agent-workspace-project) (user-error "Not in a project"))))
                 (list project (agent-workspace--monitor-read-name
                                "Trust the monitor: " project
                                (lambda (m) (and (not (plist-get m :trusted))
                                                 (not (memq (plist-get m :status) '(refused off)))))))))
  (let* ((root (agent-workspace--root project))
         (monitor (agent-workspace--monitor-named root name))
         (files (mapcar (lambda (layer) (plist-get layer :file)) (agent-workspace--monitor-untrusted monitor)))
         (viewed 0)
         (answer nil))
    (when (plist-get monitor :problem)
      (user-error "Monitor %s is refused: %s" name (plist-get monitor :problem)))
    (if (not files)
        (message "Monitor %s is trusted: it runs" name)
      (while (not answer)
        (pcase (car (read-multiple-choice
                     (format "Monitor %s runs code from %s, as Emacs itself. Let it run?"
                             name (mapconcat #'abbreviate-file-name files " and "))
                     `((?y "run it" "Let it run, remembered until its files change")
                       (?p "trust the project"
                           ,(format "Let all of %s's code run, whatever its files become (M-x agent-ui-forget-project undoes it)"
                                    (abbreviate-file-name root)))
                       (?v "view it" "Its files first, read-only, one each time; asked again after")
                       (?n "not now" "It doesn't run"))))
          (?y (if (equal (plist-get (agent-workspace--monitor-named root name) :hash) (plist-get monitor :hash))
                  (progn (dolist (layer (agent-workspace--monitor-untrusted monitor))
                           (agent-ui-dashboard-trust (plist-get layer :file) (plist-get layer :hash)))
                         (setq answer 'yes))
                (message "Monitor %s changed while you were asked: not let run" name)
                (setq answer 'no)))
          (?p (when (let ((use-short-answers nil))
                      (yes-or-no-p (format "Trust %s: let all of its code run as you, whatever its files become? "
                                           (abbreviate-file-name root))))
                (agent-ui-trust-project root)
                (setq answer 'yes)))
          (?v (view-file-other-window (nth (% viewed (length files)) files))
              (cl-incf viewed))
          (_ (setq answer 'no))))
      (when (eq answer 'yes)
        (when (agent-workspace--monitors-state root)
          (agent-workspace--monitors-read root))
        (message "Monitor %s runs" name)))))

(defun agent-workspace-monitors-reload (&optional project)
  "Read PROJECT's monitors again (default: the current project's).
They're read as its crew opens, and again as their folder changes: this
for a change that wasn't seen."
  (interactive)
  (let ((project (or project (agent-workspace-project) (user-error "Not in a project"))))
    (unless (agent-workspace--monitors-state project)
      (user-error "Its crew isn't open: its monitors run while it is"))
    (agent-workspace--monitors-read project)))

;; ====== ITS COMMANDS ======

(defun agent-workspace--monitor-output (text)
  "TEXT, a command's output: parsed when it reads as JSON, else as it is."
  (condition-case nil
      (json-parse-string text :object-type 'alist :array-type 'list :null-object nil :false-object nil)
    (json-error text)))

(defun agent-workspace--monitor-process (root name command timeout done)
  "COMMAND run in ROOT for the monitor NAME, not waited for: DONE after.
COMMAND: a list (a program and its arguments), or a string for the
shell.  DONE gets its exit status (nil: killed, after TIMEOUT seconds or
as its crew closed), its output and its error output, text.  Its process;
its start failing (no such program), that error."
  (let* ((default-directory (file-name-as-directory root))
         (output (generate-new-buffer (format " *agent-workspace monitor %s*" name)))
         (errors (generate-new-buffer (format " *agent-workspace monitor %s errors*" name)))
         (process
          (condition-case err
              (make-process
               :name (format "agent-workspace-monitor-%s" name)
               :buffer output :stderr errors :connection-type 'pipe :noquery t
               :command (if (stringp command) (list shell-file-name shell-command-switch command) command)
               :sentinel
               (lambda (process _event)
                 (unless (process-live-p process)
                   (when-let* ((timer (process-get process 'agent-workspace-timer)))
                     (cancel-timer timer))
                   (when-let* ((state (agent-workspace--monitors-state root)))
                     (plist-put state :processes (delq process (plist-get state :processes))))
                   (let ((text (with-current-buffer output (buffer-string)))
                         (failed (with-current-buffer errors (string-trim (buffer-string)))))
                     (kill-buffer output)
                     (kill-buffer errors)
                     (funcall done (and (eq (process-status process) 'exit) (process-exit-status process))
                              text failed)))))
            (error (kill-buffer output)
                   (kill-buffer errors)
                   (signal (car err) (cdr err))))))
    ;; Its errors' buffer's own process: not asked about as Emacs quits.
    (when-let* ((pipe (get-buffer-process errors)))
      (set-process-query-on-exit-flag pipe nil))
    (process-put process 'agent-workspace-timer
                 (run-at-time timeout nil (lambda () (when (process-live-p process) (delete-process process)))))
    (when-let* ((state (agent-workspace--monitors-state root)))
      (plist-put state :processes (cons process (plist-get state :processes))))
    process))

(cl-defun agent-workspace-monitor-run (monitor command callback &key timeout)
  "Run COMMAND for MONITOR without waiting: CALLBACK gets its output.

Run COMMAND for MONITOR (its status, as its function is given it) in its
project's root, without waiting, however long it takes: a list (a
program and its arguments), or a string for the shell.  Once it ends
well (exit 0), CALLBACK gets its output: parsed when it reads as JSON
\(objects as alists, arrays as lists), else its text.  Failing, said in
*Messages*, its error output's first line.  Killed as its crew closes,
or after TIMEOUT seconds (60).  Its process.

  (agent-workspace-monitor-run
   monitor \\='(\"gh\" \"run\" \"list\" \"--json\" \"conclusion\")
   (lambda (runs) (message \"%d runs\" (length runs))))"
  (let ((name (plist-get monitor :name)))
    (agent-workspace--monitor-process
     (plist-get monitor :project) name command (or timeout agent-workspace--monitor-run-timeout)
     (lambda (status text failed)
       (if (eql status 0)
           (condition-case err
               (funcall callback (agent-workspace--monitor-output text))
             (error (message "Agent workspace: monitor %s: its command's callback failed: %s"
                             name (error-message-string err))))
         (message "Agent workspace: monitor %s: %s failed (%s)%s" name
                  (if (stringp command) command (string-join command " "))
                  (if status (format "exit %d" status) "killed")
                  (if (string-empty-p failed) "" (concat ": " (car (split-string failed "\n"))))))))))

;; ====== TEMPORARY ONES ======

(defun agent-workspace--monitor-text (name when do once until made-by now)
  "The file of a temporary monitor NAME, made at NOW, as its text.
WHEN, DO, ONCE, UNTIL (a `float-time') and MADE-BY as
`agent-workspace-monitor-add' takes them."
  (let ((print-escape-newlines t)
        (print-length nil)
        (print-level nil))
    (concat (format ";;; %s.el --- Temporary monitor, made by %s -*- lexical-binding: t; -*-\n"
                    name (or made-by "the shell"))
            ";; Made with agent-workspace monitor add: deleted once it ends.\n"
            "(agent-workspace-monitor\n :version 1\n"
            (format " :when %s\n :do %s\n" (prin1-to-string when) (prin1-to-string do))
            (if once " :once t\n" "")
            (if until (format " :until %S\n" (format-time-string "%FT%T%z" until)) "")
            (if made-by (format " :made-by %S\n" made-by) "")
            (format " :made %S)\n" (format-time-string "%FT%T%z" now)))))

(cl-defun agent-workspace-monitor-add (project name &key when do once until made-by)
  "Make PROJECT's temporary monitor NAME: on WHEN, DO, until it ends.

Make PROJECT's temporary monitor NAME, in its local folder
\(.agent-shell/agent-workspace/monitors/NAME.el, out of git): WHEN its
:when, DO its :do, (:send TEXT :to NAME) or (:tell-user TEXT).  It ends
after it fires once (ONCE non-nil), at UNTIL (a `float-time'), or
whichever comes first: its file deleted, said in the room.  MADE-BY: the
agent that makes it, its name (nil: your shell, a script); its message
to another agent goes as that agent's.  Let run as it's written, said in
the room.  Its status, as `agent-workspace-monitors' gives it.  A user
error, nothing made, if NAME is taken or it's wrong.

  (agent-workspace-monitor-add
   project \"wait-barbara\" :when \\='(:agent-rest \"barbara\")
   :do \\='(:send \"barbara is at rest.\" :to \"ada\") :once t
   :made-by \"ada\")"
  (let* ((root (agent-workspace--root project))
         (file (expand-file-name (concat name ".el") (agent-workspace--monitors-local-folder root)))
         (now (float-time)))
    (unless (and (stringp name) (string-match-p "\\`[a-z0-9][a-z0-9-]*\\'" name))
      (user-error "Not a name for a monitor: %S (lowercase letters, digits and -)" name))
    (when (or (file-exists-p file)
              (file-exists-p (expand-file-name (concat name ".el") (agent-workspace--monitors-folder root)))
              (assoc name (agent-workspace--monitor-sources root)))
      (user-error "%s" (format "There's a monitor %s already" name)))
    (when (and until (<= until now))
      (user-error "Its end, %s, has passed" (format-time-string "%F %H:%M" until)))
    (let ((text (agent-workspace--monitor-text name when do once until made-by now)))
      ;; Checked as it will be read: nothing made if it's wrong.
      (agent-workspace--monitor-parse (list :name name :file file :temporary t) text)
      (make-directory (file-name-directory file) t)
      (let ((coding-system-for-write 'utf-8-unix))
        (write-region text nil file nil 'silent))
      (agent-ui-dashboard-trust file (plist-get (agent-workspace--monitor-read file) :hash))
      (when (agent-workspace--monitors-state root)
        (agent-workspace--monitors-read root))
      (let ((monitor (or (seq-find (lambda (monitor) (equal (plist-get monitor :file) file))
                                   (plist-get (agent-workspace--monitors-state root) :monitors))
                         (let ((read (agent-workspace--monitor-read file)))
                           (pcase-let ((`(,status . ,why) (agent-workspace--monitor-status-now root read)))
                             (plist-put read :status status)
                             (plist-put read :why why))))))
        (agent-workspace--monitor-say root monitor
                                      (format "made by %s: when %s, %s (%s)" (or made-by "the shell")
                                              (agent-workspace--monitor-when-text (plist-get monitor :when))
                                              (agent-workspace--monitor-do-text (plist-get monitor :do))
                                              (agent-workspace--monitor-ends-text monitor now)))
        (when (agent-workspace--monitors-state root)
          (agent-workspace--monitors-soon root))
        (agent-workspace--monitor-public root monitor)))))

(defun agent-workspace-monitor-remove (project name &optional by)
  "Remove PROJECT's temporary monitor NAME before it ends: its file deleted.
BY: who removes it, an agent's name (nil: your shell), said in the room.
A user error if PROJECT has no temporary monitor NAME (its own monitors,
committed, are removed as their files are)."
  (let* ((root (agent-workspace--root project))
         (file (expand-file-name (concat name ".el") (agent-workspace--monitors-local-folder root))))
    (cond ((file-exists-p file)
           (unless (plist-get (agent-workspace--monitor-layer file 'local) :temporary)
             (user-error "%s" (format "Monitor %s is yours, in %s: remove its file there" name
                                      agent-workspace--monitors-local-directory))))
          ((file-exists-p (expand-file-name (concat name ".el") (agent-workspace--monitors-folder root)))
           (user-error "%s" (format "Monitor %s is the project's, in %s: remove its file there" name
                                    agent-workspace--monitors-directory)))
          ((assoc name (agent-workspace--monitor-sources root))
           (user-error "%s" (format "Monitor %s is a starter: a file of its name, (agent-workspace-monitor :version 1 :off t), turns it off"
                                    name)))
          (t (user-error "No temporary monitor %s" name)))
    (agent-workspace--monitor-drop
     root (or (seq-find (lambda (monitor) (equal (plist-get monitor :file) file))
                        (plist-get (agent-workspace--monitors-state root) :monitors))
              (agent-workspace--monitor-read file))
     (format "removed by %s" (or by "the shell")))))

(provide 'agent-workspace-monitors)

;;; agent-workspace-monitors.el ends here
