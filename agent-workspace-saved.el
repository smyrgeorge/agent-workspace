;;; agent-workspace-saved.el --- The crew's configuration, saved per project  -*- lexical-binding: t; -*-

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

;; The crew's configuration, saved per project on this machine, never
;; committed.
;;
;; .agent-shell/agent-workspace/crew.json, beside the room and the inbox,
;; holds one JSON object, read with Emacs's JSON parser, never evaluated,
;; written as jq . prints it (a key a line, two spaces an indent):
;;
;;   {
;;     "version": 2,
;;     "agents": [
;;       {
;;         "name": "ada",
;;         "role": "builder",
;;         "colour": "blue",
;;         "loop": true,
;;         "panels": [
;;           "logs",
;;           "tests"
;;         ]
;;       }
;;     ],
;;     "favourites": [
;;       "ada"
;;     ],
;;     "monitors": {
;;       "paused": [
;;         "stuck-on-issue"
;;       ]
;;     },
;;     "layout": {
;;       "view": "stage",
;;       ...
;;     },
;;     "settings": {
;;       "messages": {
;;         "talk": "on",
;;         "sources_off": []
;;       },
;;       "telegram": {
;;         "threads": "on-demand"
;;       }
;;     }
;;   }
;;
;; What each agent is (its name, role, colour; its model, mode and effort when
;; not its role's; whether it's asleep; whether its loop is on
;; (coordinator-dispatch.el); whether scaling added it (scaling.el); whether
;; it's pinned (pins.el); whether you hold it, and the role it had (holds.el:
;; hold, hold_role); its kind when not Claude Code; its open panels, by
;; name, never their data), the favourites (favourites.el: their names in the
;; order marked, only once one was marked or unmarked; no key, its lead), the
;; monitors paused (monitors.el: no key, none), the layout, whether its agents
;; may message each other and the event sources that are off (the settings'
;; messages; an older file's, in its layout, read, written there no more), and
;; other packages' settings for the crew, by package
;; (`agent-workspace-crew-setting', -set: read with the rest, written back as
;; they are, never evaluated; set while the crew doesn't run, or once it
;; closed, written at once, the rest of the file as it was); never its
;; session, its state, its issue or its branch (its worktree keeps the one
;; it's on: worktree.el).  Written when the crew changes
;; (debounced), in a stable order (role order, then name), only if it
;; differs (any JSON read: an older file, one agent a line, too); its crew
;; closing leaves it as it was (written first, before any agent stops and
;; its panels close).  When the app opens with no
;; crew running, every agent in it starts again, fresh, in its worktree, with
;; its role as it is now, its panels opened again there; asleep ones stay
;; asleep, looping ones are given the next ready issue (with `agent-workspace-loop'
;; nil they're asleep: reopening never starts work by itself; woken, they
;; loop); the others wait for you.  An agent made while it doesn't run
;; (M-x, cmd, Lisp: no app) is written beside them, the rest kept as it was,
;; and they start beside it as the app opens.  One that can't start is stuck,
;; saying why; the others start.  A wrong agent is left out, said by its place
;; and name; a file that isn't JSON, or not a crew, is said, nothing starts,
;; and it's kept as it is (for you to mend) until an agent is made.  Read
;; again by hand (gR): it asks before starting or stopping one, or turning a
;; loop on.
;;
;; THE PROJECT'S CREW
;; .agent-workspace/crew.json (`agent-workspace-project-crew-file'),
;; committed: the crew a fresh clone starts, in crew.json's format with the
;; project's keys only (each agent's name, role, colour, model, mode, effort,
;; kind, loop and pin; the favourites; the layout's view, activity and minimap; the
;; settings, talk and sources_off in them), without the agents scaling added
;; that you didn't pin.  What's a machine's (an agent's asleep, scaled,
;; panels, borrowed and hold, the monitors, the layout's selected and open)
;; is ignored there.  crew.json is read over it (`agent-workspace--crew-merge'): its agents
;; whole (one that says nothing of a pin is pinned as the project's is; one
;; you unpinned says "pinned": false), then the project's it lacks, unless
;; its "removed" names them (one of the project's forgotten or renamed here;
;; an agent made again of that name takes it off); its favourites once
;; marked or unmarked here (favourites.el), else the project's; the layout
;; and the settings key by key, crew.json's first.  No crew.json: the
;; project's crew, started as
;; crew.json's would be.  Every change goes to crew.json; only
;; `agent-workspace-crew-save-project' (c's Save as the project's crew,
;; cmd crew-save) writes the project's file, the crew as it is, for you to
;; commit; but the options for scaling and the coordinator's there
;; (settings.scaling, scaling.el; settings.coordinator, coordinator-steps.el)
;; stay as they are, yours never written over them.  Not a crew file of
;; .agent-workspace/crews/ (crews.el): those list roles and counts, picked to
;; add agents; this is the crew itself.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(defvar agent-workspace--crew-reading)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--hold-role "agent-workspace-holds")
(declare-function agent-workspace--hold-set "agent-workspace-holds")
(declare-function agent-workspace-hold "agent-workspace-holds")
(declare-function agent-workspace-on-hold-p "agent-workspace-holds")
(declare-function agent-workspace--borrow-entry "agent-workspace-worktree-borrow")
(declare-function agent-workspace--borrow-entry-problem "agent-workspace-worktree-borrow")
(declare-function agent-workspace--borrow-restore "agent-workspace-worktree-borrow")
(declare-function agent-workspace--inbox-set-sources-off "agent-workspace-inbox")
(declare-function agent-workspace--minimap-set "agent-workspace-minimap")
(declare-function agent-workspace--project-role "agent-workspace-roles")
(declare-function agent-workspace--talk-set "agent-workspace-messages")
(declare-function agent-workspace-agent-panel-names "agent-workspace-panels")
(declare-function agent-workspace-loop-set "agent-workspace-coordinator-dispatch")
(declare-function agent-workspace--once-recover "agent-workspace-once")
(declare-function agent-workspace-once-p "agent-workspace-once")
(declare-function agent-workspace-pin "agent-workspace-pins")
(declare-function agent-workspace-pinned-p "agent-workspace-pins")
(declare-function agent-workspace-open-panels "agent-workspace-panels")
(declare-function agent-workspace-role-count "agent-workspace-roles")
(declare-function agent-workspace-roles "agent-workspace-roles")
(declare-function agent-workspace--starters-check "agent-workspace-roles")
(declare-function agent-workspace--worker-entries-move "agent-workspace-workers")
(declare-function agent-workspace--worker-entry-becomes-p "agent-workspace-workers")
(declare-function agent-workspace-room-post "agent-workspace-room")
(declare-function agent-workspace-set-panels "agent-workspace-panels")
(declare-function agent-workspace-worktree-ensure "agent-workspace-worktree")
(declare-function agent-workspace-worktree-directory "agent-workspace-worktree")
(declare-function agent-workspace--worktree-make "agent-workspace-worktree")
(declare-function agent-workspace--favourite-list "agent-workspace-favourites")
(declare-function agent-workspace--favourites-load "agent-workspace-favourites")
(declare-function agent-workspace--favourites-redraw "agent-workspace-favourites")
(declare-function agent-workspace--favourites-saved "agent-workspace-favourites")
(declare-function agent-workspace--monitors-load "agent-workspace-monitors")
(declare-function agent-workspace--monitors-paused "agent-workspace-monitors")
(declare-function agent-workspace--roles-checked-now "agent-workspace-roles")
(declare-function agent-workspace--scaling-check "agent-workspace-scaling")
(declare-function agent-workspace--steps-limit-check "agent-workspace-coordinator-steps")
(declare-function agent-workspace--pinned-set "agent-workspace-pins")
(declare-function agent-workspace--scaled-set "agent-workspace-scaling")
(declare-function agent-workspace-scaled-p "agent-workspace-scaling")
(declare-function agent-workspace--pause-restored "agent-workspace-pause")
(defvar agent-workspace-kinds)

;; ====== VARIABLES ======

;; agent-workspace.el's.
(defvar agent-workspace-kind)
(defvar agent-workspace-loop)
;; agent-workspace-roles.el's.
(defvar agent-workspace--roles-checked)

(defcustom agent-workspace-crew-file ".agent-shell/agent-workspace/crew.json"
  "The crew's configuration, in its project (per machine, not committed)."
  :type 'string
  :group 'agent-workspace)

(defcustom agent-workspace-project-crew-file ".agent-workspace/crew.json"
  "The project's crew, in its project (committed).

The project's crew, in its project (committed), in crew.json's format: read
under `agent-workspace-crew-file', which says what this machine changed.
Written only by \\[agent-workspace-crew-save-project]."
  :type 'string
  :group 'agent-workspace)

(defvar agent-workspace--crew-timers (make-hash-table :test #'equal)
  "A project's crew.json to write: its timer.")

(defvar agent-workspace--crew-closed (make-hash-table :test #'equal)
  "The projects whose crew was closed.

The projects whose crew was closed, or whose crew.json wasn't a crew as it
opened (no agent made since): crew.json kept as it was then, whatever changes
in their app after.")

(defvar agent-workspace--crew-kept (make-hash-table :test #'equal)
  "A project's saved crew while it doesn't run, its first agent made then.

A project's saved crew while it doesn't run, its first agent made then
\(\\[execute-extended-command], cmd, Lisp: no app opened it): CREW as
`agent-workspace-crew-read' reads it.  crew.json keeps its other agents
and its layout as they were, beside what runs, and its app opening starts
them.")

(defvar agent-workspace--crew-left-out (make-hash-table :test #'equal)
  "A project's crew.json entries left out as wrong when it was last read.

A project's crew.json entries left out as wrong when it was last read
\(as JSON had them): written back as they were, for you to mend.")

(defvar agent-workspace--crew-seen (make-hash-table :test #'equal)
  "A project's crew.json's text as this Emacs last read or wrote it:
one changed on disk since (by hand) isn't overwritten until it's read
\(gR).")

(defvar agent-workspace--crew-stale-said (make-hash-table :test #'equal)
  "The projects whose crew.json was found changed on disk: said once.")

(defvar agent-workspace--crew-panels (make-hash-table :test #'eq :weakness 'key)
  "An agent started again asleep (or stuck):
its panels in crew.json, kept there and opened once its session starts.")

(defvar agent-workspace--crew-loading nil
  "Non-nil while a crew starts from its crew.json: nothing written meanwhile.")

(defvar agent-workspace--crew-settings (make-hash-table :test #'equal)
  "A project's crew's settings of other packages, as crew.json has them.

A project's crew's settings of other packages, as crew.json has them
\(`agent-workspace--crew-json-as-is'): (:telegram (:threads
\"on-demand\")).  Read the first time asked, again as its crew opens,
its first agent is made and gR.")

(defvar agent-workspace--crew-project-settings (make-hash-table :test #'equal)
  "A project's crew's settings of other packages, as its project file has them.

A project's crew's settings of other packages, as its project crew file
\(`agent-workspace-project-crew-file') has them, under crew.json's
\(variable `agent-workspace--crew-settings'): read with them.")

(defvar agent-workspace--crew-removed (make-hash-table :test #'equal)
  "A project's agents of its project crew file forgotten on this machine.

A project's agents of its project crew file
\(`agent-workspace-project-crew-file') forgotten on this machine, their
names: crew.json's \"removed\", none of them started again.  Read the
first time asked, again as its crew opens, its first agent is made and
gR.")

(defvar agent-workspace-crew-setting-functions nil
  "Called with a project, a package and a key, as a crew's setting changes.

Called with a project (its root), a package and a key (symbols:
`telegram', `threads') each time one of its crew's settings changes:
set or removed (`agent-workspace-crew-setting-set'), or read again from
its crew.json changed by hand (gR, its crew opened).  Read it anew with
`agent-workspace-crew-setting'.")

;; ====== JSON ======

(defun agent-workspace--crew-path (project)
  "PROJECT's crew.json."
  (expand-file-name agent-workspace-crew-file project))

(defun agent-workspace--crew-file-name ()
  "The crew's file as its problems and questions name it: crew.json."
  (file-name-nondirectory agent-workspace-crew-file))

(defun agent-workspace--project-crew-path (project)
  "PROJECT's project crew file: its .agent-workspace/crew.json."
  (expand-file-name agent-workspace-project-crew-file project))

(defun agent-workspace--crew-file-text (file)
  "FILE's text, read as UTF-8, or nil if it can't be read."
  (when (file-readable-p file)
    (with-temp-buffer
      (let ((coding-system-for-read 'utf-8)) (insert-file-contents file))
      (buffer-string))))

(defun agent-workspace--crew-json-pretty (value &optional indent)
  "VALUE as JSON text as jq .
prints it, INDENT spaces in (0): a plist an object, a key a line; a
vector an array, an element a line; an empty one []; a scalar as
`agent-workspace--crew-json' has it."
  (let* ((indent (or indent 0))
         (in (make-string (+ indent 2) ?\s))
         (out (make-string indent ?\s)))
    (cond ((and (vectorp value) (> (length value) 0))
           (concat "[\n"
                   (mapconcat (lambda (element)
                                (concat in (agent-workspace--crew-json-pretty element (+ indent 2))))
                              value ",\n")
                   "\n" out "]"))
          ((vectorp value) "[]")
          ((and (consp value) (keywordp (car value)))
           (concat "{\n"
                   (mapconcat (lambda (pair)
                                (concat in (agent-workspace--crew-json (substring (symbol-name (car pair)) 1))
                                        ": " (agent-workspace--crew-json-pretty (cadr pair) (+ indent 2))))
                              (seq-partition value 2) ",\n")
                   "\n" out "}"))
          (t (agent-workspace--crew-json value)))))

(defun agent-workspace--crew-json (value)
  "VALUE as JSON text, spaced to read (\", \" and \": \"):
a plist an object (its keys without their colon), a vector an array, t
true, :false false, nil null; a string, a number as `json-serialize' has
them."
  (cond ((eq value t) "true")
        ((eq value :false) "false")
        ((null value) "null")
        ((vectorp value) (concat "[" (mapconcat #'agent-workspace--crew-json value ", ") "]"))
        ((and (consp value) (keywordp (car value)))
         (concat "{"
                 (mapconcat (lambda (pair)
                              (concat (agent-workspace--crew-json (substring (symbol-name (car pair)) 1))
                                      ": " (agent-workspace--crew-json (cadr pair))))
                            (seq-partition value 2) ", ")
                 "}"))
        ;; Its UTF-8 bytes, decoded: text again.
        (t (decode-coding-string (json-serialize value) 'utf-8 t))))

(defun agent-workspace--crew-json-as-is (text)
  "TEXT, JSON, as it is, to be written back unchanged:
an object a plist, an array a vector, false :false, null :null, {} nil.
{\"a\": [false, null, {}]} is (:a [:false :null nil]).  A `json-error' if
it isn't JSON."
  (json-parse-string text :object-type 'plist :array-type 'array :null-object :null :false-object :false))

(defun agent-workspace--crew-json-printed (value)
  "VALUE, JSON as it is (`agent-workspace--crew-json-as-is'), to print:
as `agent-workspace--crew-json' takes it, null nil and {} an empty hash
table (printed {}).  (:a [:false :null nil]) prints {\"a\": [false,
null, {}]}."
  (cond ((null value) (make-hash-table))
        ((eq value :null) nil)
        ((vectorp value) (vconcat (mapcar #'agent-workspace--crew-json-printed value)))
        ((and (consp value) (keywordp (car value)))
         (cl-loop for (key element) on value by #'cddr
                  append (list key (agent-workspace--crew-json-printed element))))
        (t value)))

;; ====== READING ======

(defun agent-workspace-crew-read (project &optional peek)
  "Read PROJECT's crew.json (JSON, never evaluated), its project's under it:
\(CREW . PROBLEMS), CREW a plist (:agents, a list of agent plists that
are right, :favourites if it says, a list of names, :paused-monitors,
the monitors paused, :removed, the project's agents forgotten here,
:layout, :messages, its talk and sources_off if it says) as the code
takes them (symbols where it takes symbols, false and null nil); its
:settings, other packages', as JSON has them
\(`agent-workspace--crew-json-as-is': written back unchanged,
`agent-workspace-crew-setting' reads one); nil without a file or with
one that isn't JSON or isn't a crew; PROBLEMS, each \"crew.json:
what\".  An agent entry that's wrong is left out, said by its place and
name.  With a project crew file (`agent-workspace-project-crew-file')
too, the two as one (`agent-workspace--crew-merge'); with it alone, its
crew.  PEEK: only looked at, not as this Emacs reading it
\(`agent-workspace--crew-seen': one changed by hand still isn't
written); `settings', its agents not read either: checking one asks for
its role, and the roles for a setting (`agent-workspace--starters-p')."
  (let ((text (agent-workspace--crew-file-text (agent-workspace--crew-path project)))
        (shared (agent-workspace--crew-file-text (agent-workspace--project-crew-path project)))
        (no-agents (eq peek 'settings)))
    (when (and text (not peek))
      (puthash (agent-workspace--root project) text agent-workspace--crew-seen)
      (remhash (agent-workspace--root project) agent-workspace--crew-stale-said))
    (when (or text shared)
      (pcase-let ((`(,mine . ,mine-problems)
                   (and text (agent-workspace--crew-parse text (agent-workspace--crew-file-name) project nil no-agents)))
                  (`(,ours . ,our-problems)
                   (and shared (agent-workspace--crew-parse shared agent-workspace-project-crew-file project t no-agents))))
        ;; crew.json that isn't a crew: nothing, for you to mend, whatever
        ;; the project's says.
        (cons (cond ((and text (not mine)) nil)
                    (ours (agent-workspace--crew-merge mine ours))
                    (t mine))
              (append mine-problems our-problems))))))

(defconst agent-workspace--crew-shared-layout '(:view :activity :minimap)
  "The layout's keys a project crew file holds, as read:
the others (selected, open) are this machine's.")

(defun agent-workspace--crew-parse (text name project &optional shared no-agents)
  "TEXT, a crew file of PROJECT's, read as JSON (never evaluated).

TEXT, a crew file of PROJECT's, read as JSON (never evaluated): (CREW .
PROBLEMS), CREW as `agent-workspace-crew-read' gives it, nil if TEXT
isn't JSON or isn't a crew; PROBLEMS, each \"NAME: what\".  SHARED: the
project's crew file, whose agents' asleep, scaled, panels, borrowed and hold,
monitors, removed, and its layout's selected and open, this machine's, are
ignored.  NO-AGENTS: its agents aren't read."
  (let* ((problems nil)
         (agents nil)
         (left-out nil)
         (favourites nil)
         (paused nil)
         (removed nil)
         (layout nil)
         (messages nil)
         (settings nil)
         ;; Not JSON: t, or the line where it isn't.
         (not-json nil)
         (data (condition-case err
                   (json-parse-string text :object-type 'plist :array-type 'array
                                      :null-object nil :false-object nil)
                 ;; Its line the first number said: (LINE COLUMN
                 ;; POSITION), Emacs 29's (MESSAGE SOURCE LINE ...).
                 (json-error (setq not-json (or (seq-find #'integerp (cdr err)) t)) nil))))
    (cl-flet ((problem (format &rest args)
                (push (concat name ": " (apply #'format format args)) problems)))
      (cond
       (not-json
        (problem "not a crew: not JSON%s" (if (integerp not-json) (format " (line %d)" not-json) ""))
        (setq layout :wrong))
       ((not (and (consp data) (keywordp (car data))))
        (problem "not a crew: not a JSON object")
        (setq layout :wrong))
       ((not (vectorp (plist-get data :agents)))
        (problem "not a crew: its \"agents\" aren't a list")
        (setq layout :wrong))
       (t
        (cl-loop for key in data by #'cddr
                 unless (memq key '(:version :agents :favourites :monitors :removed :layout :settings))
                 do (problem "unknown key %s: ignored"
                             (agent-workspace--crew-json (substring (symbol-name key) 1))))
        (seq-do-indexed
         (lambda (entry i)
           (let* ((entry (if (and shared (consp entry) (keywordp (car entry)))
                             (cl-loop for (key value) on entry by #'cddr
                                      unless (memq key '(:asleep :scaled :panels :borrowed :hold :hold_role)) append (list key value))
                           entry))
                  (why (let ((agent-workspace--crew-reading project))
                         (agent-workspace--crew-entry-problem entry agents)))
                  (name (and (consp entry) (plist-get entry :name))))
             (if why
                 (progn
                   (problem "agent %d%s: %s: left out" (1+ i)
                            (if (agent-workspace-name-valid-p name) (format " (%s)" name) "")
                            why)
                   (push entry left-out))
               (push (agent-workspace--crew-entry-read entry) agents))))
         (unless no-agents (plist-get data :agents)))
        ;; Said, even empty: exactly those (an older file's none: its lead).
        (when (plist-member data :favourites)
          (let ((json (plist-get data :favourites)))
            (if (and (vectorp json) (seq-every-p #'agent-workspace-name-valid-p json))
                (setq favourites (list :favourites (delete-dups (append json nil))))
              (problem "its favourites %s aren't a list of agents' names: ignored"
                       (agent-workspace--crew-json json)))))
        (when-let* (((not shared))
                    (json (plist-get data :monitors)))
          (if (and (consp json) (keywordp (car json))
                   (vectorp (plist-get json :paused))
                   (seq-every-p (lambda (name) (and (stringp name) (not (string-empty-p name))))
                                (plist-get json :paused)))
              (progn
                (cl-loop for key in json by #'cddr
                         unless (eq key :paused)
                         do (problem "its monitors' %s: unknown, ignored"
                                     (agent-workspace--crew-json (substring (symbol-name key) 1))))
                (setq paused (list :paused-monitors (delete-dups (append (plist-get json :paused) nil)))))
            (problem "its monitors %s aren't {\"paused\": [their names]}: ignored"
                     (agent-workspace--crew-json json))))
        (when-let* (((not shared))
                    (json (plist-get data :removed)))
          (if (and (vectorp json) (seq-every-p #'agent-workspace-name-valid-p json))
              (setq removed (list :removed (delete-dups (append json nil))))
            (problem "its removed %s aren't a list of agents' names: ignored"
                     (agent-workspace--crew-json json))))
        (let ((json (plist-get data :layout)))
          (cond ((null json))
                ((not (and (consp json) (keywordp (car json))))
                 (problem "its layout isn't an object: ignored"))
                (t (setq layout (agent-workspace--crew-layout-read json #'problem)
                         ;; An older file's: they were there.
                         messages (agent-workspace--crew-messages-read json "its layout's" #'problem))
                   (when shared
                     (setq layout (cl-loop for (key value) on layout by #'cddr
                                           when (memq key agent-workspace--crew-shared-layout)
                                           append (list key value)))))))
        ;; Read again as it is (false and null kept apart from {}), to
        ;; be written back unchanged.
        (when (plist-member data :settings)
          (let ((read (agent-workspace--crew-settings-read
                       (plist-get (agent-workspace--crew-json-as-is text) :settings) #'problem)))
            (setq messages (agent-workspace--crew-plist-over
                            (agent-workspace--crew-messages-read
                             (agent-workspace--crew-setting-lisp (plist-get read :messages))
                             "its settings' messages'" #'problem)
                            messages)
                  settings (list :settings (agent-workspace--crew-settings-others read))))))))
    (cons (unless (eq layout :wrong)
            (append (list :agents (nreverse agents) :layout layout)
                    (and messages (list :messages messages))
                    favourites
                    paused
                    removed
                    settings
                    (and left-out (list :left-out (nreverse left-out)))))
          (nreverse problems))))

(defun agent-workspace--crew-merge (mine ours)
  "MINE, crew.json's crew, over OURS, its project crew file's: one crew.

MINE, crew.json's crew, over OURS, its project crew file's
\(`agent-workspace-project-crew-file'), both as
`agent-workspace--crew-parse' reads them (MINE nil: no crew.json), as one
crew.  Its agents MINE's, whole (one that says nothing of a pin is
pinned if OURS's is), then those of OURS MINE has none of
\(nor one left out) of that name, unless MINE's :removed names them;
its layout and its messages MINE's, with OURS's keys MINE doesn't say;
MINE's favourites, monitors, removed and settings, OURS's favourites and
settings as :project-favourites and :project-settings.  MINE ada
\(builder, cyan), OURS ada (builder, blue) and ken (scribe): ada (cyan),
then ken."
  (let* ((removed (plist-get mine :removed))
         (names (mapcar (lambda (entry) (and (consp entry) (keywordp (car entry)) (plist-get entry :name)))
                        (append (plist-get mine :agents) (plist-get mine :left-out))))
         (messages (agent-workspace--crew-plist-over (plist-get mine :messages) (plist-get ours :messages))))
    (append (list :agents (append (mapcar (lambda (entry)
                                            (if (and (not (plist-member entry :pinned))
                                                     (seq-find (lambda (other)
                                                                 (and (equal (plist-get other :name) (plist-get entry :name))
                                                                      (plist-get other :pinned)))
                                                               (plist-get ours :agents)))
                                                (append entry (list :pinned t))
                                              entry))
                                          (plist-get mine :agents))
                                  (seq-remove (lambda (entry) (or (member (plist-get entry :name) names)
                                                                  (member (plist-get entry :name) removed)))
                                              (plist-get ours :agents)))
                  :layout (agent-workspace--crew-plist-over (plist-get mine :layout) (plist-get ours :layout)))
            (and messages (list :messages messages))
            (and (plist-member mine :favourites) (list :favourites (plist-get mine :favourites)))
            (and (plist-member ours :favourites) (list :project-favourites (plist-get ours :favourites)))
            (and (plist-member mine :paused-monitors) (list :paused-monitors (plist-get mine :paused-monitors)))
            (and removed (list :removed removed))
            (and (plist-member mine :settings) (list :settings (plist-get mine :settings)))
            (and (plist-member ours :settings) (list :project-settings (plist-get ours :settings)))
            (and (plist-member mine :left-out) (list :left-out (plist-get mine :left-out))))))

(defvar agent-workspace--crew-reading nil
  "The project whose crew.json is read: its entries' roles' kinds.")

(defun agent-workspace--crew-entry-kind (entry)
  "ENTRY's kind:
its own (crew.json's), else its role's, else `agent-workspace-kind'."
  (let ((kind (plist-get entry :kind)))
    (or (and (stringp kind) (car (assq (intern kind) agent-workspace-kinds)))
        (and agent-workspace--crew-reading (stringp (plist-get entry :role))
             (plist-get (funcall agent-workspace-role-function agent-workspace--crew-reading
                                 (plist-get entry :role))
                        :kind))
        agent-workspace-kind)))

(defun agent-workspace--crew-entry-modes (entry)
  "The modes crew.json's ENTRY's mode must be one of: Claude Code's, or nil.
nil for another kind: its mode any string."
  (let ((kind (agent-workspace--crew-entry-kind entry)))
    (and (agent-workspace-kind-claude-code-p kind) (agent-workspace-kind-modes kind))))

(defun agent-workspace--crew-entry-problem (entry before)
  "What's wrong with ENTRY, an agent of crew.json as JSON has it.

What's wrong with ENTRY, an agent of crew.json as JSON has it (BEFORE: the
ones read already), or nil.  Its mode is checked against its kind's
\(Claude Code's ids; another's own, if known)."
  (let* ((name (and (consp entry) (plist-get entry :name)))
         (shown #'agent-workspace--crew-json)
         (not-boolean (and (consp entry)
                           (seq-find (lambda (key) (not (memq (plist-get entry key) '(t nil))))
                                     '(:asleep :loop :scaled :pinned :worker :hold)))))
    (cond ((not (and (consp entry) (keywordp (car entry))))
           "an agent is an object: {\"name\": ..., \"role\": ...}")
          ((not (agent-workspace-name-valid-p name))
           (format "not a name: %s" (funcall shown name)))
          ((seq-find (lambda (other) (equal (plist-get other :name) name)) before)
           "its name twice")
          ;; A worker has one only while it holds an issue.
          ((not (or (stringp (plist-get entry :role))
                    (and (eq (plist-get entry :worker) t) (null (plist-get entry :role)))))
           "no role")
          ((and (plist-member entry :colour) (not (member (plist-get entry :colour) agent-workspace-colours)))
           (format "its colour %s isn't one of %s" (funcall shown (plist-get entry :colour))
                   (string-join agent-workspace-colours ", ")))
          ;; Its mode Claude Code's, else a string: another kind's ids
          ;; change with its adapter (Codex's did), and aren't refused.
          ((and (plist-member entry :mode)
                (let ((modes (agent-workspace--crew-entry-modes entry)))
                  (if modes
                      (not (member (plist-get entry :mode) modes))
                    (not (stringp (plist-get entry :mode))))))
           (let ((modes (agent-workspace--crew-entry-modes entry)))
             (if modes
                 (format "its mode %s isn't one of %s" (funcall shown (plist-get entry :mode))
                         (string-join modes ", "))
               (format "its mode %s isn't a string" (funcall shown (plist-get entry :mode))))))
          ((let ((kind (plist-get entry :kind)))
             (and (plist-member entry :kind)
                  (not (and (stringp kind) (assq (intern kind) agent-workspace-kinds)))))
           (format "its kind %s isn't one of %s" (funcall shown (plist-get entry :kind))
                   (mapconcat (lambda (kind) (symbol-name (car kind))) agent-workspace-kinds ", ")))
          ((and (plist-get entry :model) (not (stringp (plist-get entry :model))))
           (format "its model %s isn't a string" (funcall shown (plist-get entry :model))))
          ((and (plist-get entry :effort) (not (stringp (plist-get entry :effort))))
           (format "its effort %s isn't a string" (funcall shown (plist-get entry :effort))))
          ((and (plist-get entry :hold_role) (not (stringp (plist-get entry :hold_role))))
           (format "its hold_role %s isn't a string" (funcall shown (plist-get entry :hold_role))))
          (not-boolean
           (format "its %s %s isn't true or false" (substring (symbol-name not-boolean) 1)
                   (funcall shown (plist-get entry not-boolean))))
          ((let ((panels (plist-get entry :panels)))
             (not (and (or (null panels) (vectorp panels))
                       (seq-every-p (lambda (name) (and (stringp name) (not (string-empty-p name)))) panels))))
           (format "its panels %s aren't a list of names" (funcall shown (plist-get entry :panels))))
          ((agent-workspace--borrow-entry-problem (plist-get entry :borrowed))))))

(defun agent-workspace--crew-entry-read (entry)
  "ENTRY, a right agent of crew.json, as the code takes it:
only what it says (nothing false or null, but a pin: unpinned here goes
over the project's), its kind a symbol, its panels a list."
  (cl-loop for key in '(:name :worker :role :colour :model :mode :effort :asleep :loop :scaled :pinned :hold
                       :hold_role :kind :panels :borrowed)
           for value = (plist-get entry key)
           when (or (and value (not (equal value [])))
                    (and (eq key :pinned) (plist-member entry key)))
           append (list key (pcase key
                              (:kind (intern value))
                              (:panels (append value nil))
                              (_ value)))))

(defun agent-workspace--crew-layout-read (layout problem)
  "LAYOUT, crew.json's, as the code takes it:
view, activity and an older file's room symbols; an older file's talk
and sources_off left out (`agent-workspace--crew-messages-read');
PROBLEM, a function as `format', said of what's wrong (left out)."
  (cl-loop for (key value) on layout by #'cddr
           append (pcase key
                    ((or :view :activity :room)
                     (if (stringp value)
                         (list key (intern value))
                       (funcall problem "its layout's %s %s isn't a name: ignored"
                                (substring (symbol-name key) 1) (agent-workspace--crew-json value))
                       nil))
                    ((or :talk :sources_off) nil)
                    (_ (list key value)))))

(defun agent-workspace--crew-messages-read (json where problem)
  "JSON's talk and sources_off, as the code takes them, only what it says.

JSON's talk and sources_off (an object of crew.json's, its settings'
messages or an older file's layout), as the code takes them, only what
it says: {\"talk\": \"ask\", \"sources_off\": [[\"ci\", \"#all\"]]} is
\(:talk ask :sources-off ((\"ci\" . \"#all\"))).  PROBLEM, a function as
`format', said of what's wrong (left out), WHERE it is first (\"its
layout's\")."
  (cl-loop for (key value) on json by #'cddr
           append (pcase key
                    (:talk
                     (if (stringp value)
                         (list :talk (intern value))
                       (funcall problem "%s talk %s isn't a name: ignored" where (agent-workspace--crew-json value))
                       nil))
                    (:sources_off
                     (if (and (or (null value) (vectorp value))
                              (seq-every-p (lambda (pair)
                                             (and (vectorp pair) (= (length pair) 2)
                                                  (stringp (aref pair 0)) (stringp (aref pair 1))))
                                           value))
                         (list :sources-off (mapcar (lambda (pair) (cons (aref pair 0) (aref pair 1))) value))
                       (funcall problem "%s sources_off %s isn't a list of [source, target]: ignored" where
                                (agent-workspace--crew-json value))
                       nil)))))

(defun agent-workspace--crew-plist-over (mine ours)
  "MINE, a plist, with OURS's keys it doesn't have after."
  (append mine (cl-loop for (key value) on ours by #'cddr
                        unless (plist-member mine key) append (list key value))))

(defun agent-workspace--crew-json-object-p (value)
  "Non-nil if VALUE, JSON as it is, is an object: a plist, or nil ({})."
  (or (null value) (and (consp value) (keywordp (car value)))))

(defun agent-workspace--crew-settings-read (settings problem)
  "SETTINGS, crew.json's, as it is (`agent-workspace--crew-json-as-is'):
an object of packages' settings, each an object of its own:
\(:telegram (:threads \"on-demand\")).  What isn't an object said with
PROBLEM, a function as `format', and left out."
  (if (not (agent-workspace--crew-json-object-p settings))
      (progn (funcall problem "its settings %s aren't an object, a package's settings each: ignored"
                      (agent-workspace--crew-json (agent-workspace--crew-json-printed settings)))
             nil)
    (cl-loop for (package value) on settings by #'cddr
             if (agent-workspace--crew-json-object-p value)
             append (list package value)
             else do (funcall problem "its settings' %s %s isn't an object: ignored"
                              (agent-workspace--crew-json (substring (symbol-name package) 1))
                              (agent-workspace--crew-json (agent-workspace--crew-json-printed value))))))

;; ====== WRITING ======

(defun agent-workspace--crew-entry (agent &optional pinned)
  "AGENT as crew.json has it, for `agent-workspace--crew-json':
only what isn't its role's.  PINNED: the names the project's crew pins;
one of them that isn't here says so."
  (let ((role (agent-workspace-role agent)))
    (append (list :name (agent-workspace-agent-name agent))
            (and (agent-workspace-worker-p agent) (list :worker t))
            ;; A worker's, while it holds an issue.
            (and (agent-workspace-agent-role agent) (list :role (agent-workspace-agent-role agent)))
            (list :colour (agent-workspace-agent-colour agent))
            (let ((model (agent-workspace-agent-model agent)))
              (and model (not (equal model (plist-get role :model))) (list :model model)))
            ;; Its own mode, unless it's the one it would have anyway.
            (let ((mode (agent-workspace-agent-mode agent)))
              (and mode (not (equal mode (agent-workspace-role-mode role (agent-workspace-agent-kind agent))))
                   (list :mode mode)))
            (let ((effort (agent-workspace-agent-effort agent)))
              (and effort (not (equal effort (plist-get role :effort))) (list :effort effort)))
            (and (eq (agent-workspace-agent-state agent) 'asleep) (list :asleep t))
            (and (agent-workspace-agent-loop agent) (list :loop t))
            (and (agent-workspace-scaled-p agent) (list :scaled t))
            (cond ((agent-workspace-pinned-p agent) (list :pinned t))
                  ((member (agent-workspace-agent-name agent) pinned) (list :pinned :false)))
            (when (agent-workspace-on-hold-p agent)
              (append (list :hold t)
                      (when-let* ((role (agent-workspace--hold-role agent))) (list :hold_role role))))
            ;; One given it, not the one its role would have (its kind:,
            ;; else agent-workspace-kind): said, so it starts again as it
            ;; was; else its role's, following it.
            (when (and (agent-workspace-agent-kind-given agent)
                       (not (eq (agent-workspace-agent-kind agent) (or (plist-get role :kind) agent-workspace-kind))))
              (list :kind (symbol-name (agent-workspace-agent-kind agent))))
            (let ((panels (or (agent-workspace-agent-panel-names agent)
                              (gethash agent agent-workspace--crew-panels))))
              (and panels (list :panels (vconcat panels))))
            (let ((borrowed (agent-workspace--borrow-entry agent)))
              (and borrowed (list :borrowed borrowed))))))

(defun agent-workspace--crew-kept-entry (entry)
  "ENTRY, an agent of a kept crew as `agent-workspace-crew-read' read it.

ENTRY, an agent of a kept crew as `agent-workspace-crew-read' read it, as
crew.json has it again, for `agent-workspace--crew-json'."
  (cl-loop for (key value) on entry by #'cddr
           append (list key (pcase key
                              (:kind (symbol-name value))
                              (:panels (vconcat value))
                              (:pinned (if value t :false))
                              (_ value)))))

(defun agent-workspace--crew-layout (project app kept)
  "PROJECT's layout as crew.json has it: its APP's;
with no app, KEPT's (a kept crew's layout, as read) where it says."
  (let* ((selected (and app (agent-workspace--app-selected app)))
         (selected (and selected (not (agent-workspace-once-p selected)) selected))
         (layout (list :view "stage"
                       ;; Its Activity panel full size (V), open on the
                       ;; stage, or folded there.  An older file's room
                       ;; under the stage ("room") is read, not written.
                       :activity (cond ((not app) "folded")
                                       ((eq (agent-workspace--app-view app) 'activity) "full")
                                       ((agent-workspace--activity-pane-open-p app) "open")
                                       (t "folded"))
                       :selected (and selected (agent-workspace-agent-name selected))
                       :open (if (and app (agent-workspace--app-open app)) t :false)
                       :minimap (if (and (fboundp 'agent-workspace-minimap-shown-p)
                                         (agent-workspace-minimap-shown-p project))
                                    t
                                  :false))))
    (when-let* (((not app))
                (saved kept))
      (when (stringp (plist-get saved :selected))
        (setq layout (plist-put layout :selected (plist-get saved :selected))))
      (dolist (key '(:open :minimap))
        (when (plist-member saved key)
          (setq layout (plist-put layout key (if (plist-get saved key) t :false)))))
      (when (memq (plist-get saved :activity) '(open folded full))
        (setq layout (plist-put layout :activity (symbol-name (plist-get saved :activity))))))
    layout))

(defun agent-workspace--crew-settings-full (project settings app kept)
  "SETTINGS, PROJECT's crew's other packages', with its messages first.

Its messages' talk and sources_off as they are now; with no APP, KEPT's
\(a kept crew's messages, as read) where it says.  Any other key
SETTINGS has in messages is kept after them."
  (let* ((saved (and (not app) kept))
         (talk (cond ((car (memq (plist-get saved :talk) '(off ask on))))
                     ;; As it says, even while agents may not talk.
                     ((fboundp 'agent-workspace--talk-switch) (agent-workspace--talk-switch project))
                     (t 'on)))
         (off (cond ((plist-member saved :sources-off) (plist-get saved :sources-off))
                    ((fboundp 'agent-workspace-inbox-sources-off) (agent-workspace-inbox-sources-off project)))))
    (append (list :messages
                  (append (list :talk (symbol-name talk)
                                :sources_off (vconcat (mapcar (lambda (pair) (vector (car pair) (cdr pair))) off)))
                          (plist-get (agent-workspace--crew-settings-others settings) :messages)))
            (agent-workspace--crew-plist-with settings :messages :remove))))

(defun agent-workspace--crew-entries (project kept)
  "PROJECT's agents as crew.json has them, KEPT's not running beside them:
in role order, then by name; never one made for one job (once.el).  KEPT
a kept crew
\(`agent-workspace--crew-kept'), or nil."
  (let ((roles (mapcar #'car (agent-workspace-roles project)))
        (pinned (seq-keep (lambda (entry) (and (plist-get entry :pinned) (plist-get entry :name)))
                          (agent-workspace--crew-project-agents project))))
    (seq-sort (lambda (a b)
                (let ((ra (or (cl-position (plist-get a :role) roles :test #'equal) 99))
                      (rb (or (cl-position (plist-get b :role) roles :test #'equal) 99)))
                  (if (= ra rb)
                      (string< (plist-get a :name) (plist-get b :name))
                    (< ra rb))))
              (append (mapcar (lambda (agent) (agent-workspace--crew-entry agent pinned))
                              (seq-remove #'agent-workspace-once-p (agent-workspace-agents project)))
                      (mapcar #'agent-workspace--crew-kept-entry
                              (seq-remove (lambda (entry) (agent-workspace-agent (plist-get entry :name) project))
                                          (plist-get kept :agents)))))))

(defun agent-workspace-crew-text (project)
  "PROJECT's crew as crew.json's text, as jq .
prints it; with a kept crew (`agent-workspace--crew-kept'), its agents
not running too."
  (let* ((kept (gethash (agent-workspace--root project) agent-workspace--crew-kept))
         (entries (agent-workspace--crew-entries project kept))
         (names (mapcar (lambda (entry) (plist-get entry :name)) entries))
         ;; Those left out as wrong, after, as they were.
         (entries (append entries
                          (seq-remove (lambda (entry) (and (consp entry) (member (plist-get entry :name) names)))
                                      (gethash (agent-workspace--root project) agent-workspace--crew-left-out))))
         (app (and (fboundp 'agent-workspace--app) (agent-workspace--app project)))
         (favourites (if (fboundp 'agent-workspace--favourites-saved)
                         (agent-workspace--favourites-saved project)
                       :lead))
         (paused (and (fboundp 'agent-workspace--monitors-paused)
                      (agent-workspace--monitors-paused project))))
    (concat (agent-workspace--crew-json-pretty
             (append (list :version 2
                           :agents (vconcat entries))
                     ;; Only while one of the project's is forgotten here.
                     (when-let* ((removed (agent-workspace--crew-removed project)))
                       (list :removed (vconcat removed)))
                     ;; Only once one was marked or unmarked (none: its lead),
                     ;; each one of the crew's.
                     (unless (eq favourites :lead)
                       (list :favourites
                             (vconcat (seq-filter
                                       (lambda (name)
                                         (seq-find (lambda (entry)
                                                     (and (consp entry) (keywordp (car entry))
                                                          (equal (plist-get entry :name) name)))
                                                   entries))
                                       favourites))))
                     ;; Only while one is paused.
                     (when paused
                       (list :monitors (list :paused (vconcat paused))))
                     (list :layout (agent-workspace--crew-layout project app (plist-get kept :layout)))
                     ;; Its messages', then other packages', as they are.
                     (list :settings (agent-workspace--crew-json-printed
                                      (agent-workspace--crew-settings-full
                                       project (agent-workspace--crew-settings project)
                                       app (plist-get kept :messages))))))
            "\n")))

(defun agent-workspace-crew-saved (project)
  "The agents of PROJECT's saved crew not running, as crew.json keeps them.

The agents of PROJECT's saved crew not running, as crew.json keeps them
\(`agent-workspace-crew-text'), each a plist as `agent-workspace-crew-read'
reads it: a kept crew's (`agent-workspace--crew-kept'); with none running
and nothing kept, crew.json's, if it reads as a crew (only looked at)."
  (let ((saved (cond ((gethash (agent-workspace--root project) agent-workspace--crew-kept))
                     ((not (agent-workspace-agents project))
                      (car (agent-workspace-crew-read project t))))))
    (seq-remove (lambda (entry) (agent-workspace-agent (plist-get entry :name) project))
                (plist-get saved :agents))))

(defun agent-workspace-crew-members (project)
  "PROJECT's crew, running or not:
\((NAME . ROLE)...), ROLE nil for a worker with no issue: the agents
running, then those of its saved crew not running
\(`agent-workspace-crew-saved')."
  (append (mapcar (lambda (agent) (cons (agent-workspace-agent-name agent) (agent-workspace-agent-role agent)))
                  (agent-workspace-agents project))
          (mapcar (lambda (entry)
                    (cons (plist-get entry :name)
                          ;; One that becomes a worker as the crew starts.
                          (and (not (agent-workspace--worker-entry-becomes-p project entry)) (plist-get entry :role))))
                  (agent-workspace-crew-saved project))))

(defun agent-workspace--crew-workers (project)
  "How many workers PROJECT's crew has, running or not.
Those its crew.json keeps too, as `agent-workspace-crew-members' has them."
  (+ (seq-count #'agent-workspace-worker-p (agent-workspace-agents project))
     (seq-count (lambda (entry) (or (plist-get entry :worker) (agent-workspace--worker-entry-becomes-p project entry)))
                (agent-workspace-crew-saved project))))

(defun agent-workspace--crew-written-p (project)
  "Non-nil if PROJECT's crew.json is written as its crew changes:
its crew not closed (`agent-workspace--crew-closed'), and running (its
agents, its app or a kept crew)."
  (let ((key (agent-workspace--root project)))
    (not (or (gethash key agent-workspace--crew-closed)
             (and (not (agent-workspace-agents project))
                  (not (and (fboundp 'agent-workspace--app) (agent-workspace--app project)))
                  (not (gethash key agent-workspace--crew-kept)))))))

(defun agent-workspace-crew-save (&optional project)
  "Write PROJECT's crew.json now (default: the current project's).

Write PROJECT's crew.json now (default: the current project's), if what
it holds changed.  Not for a crew closed (its app open or not, until an agent
is made there again): crew.json keeps it as it was.  Its role files checked
once (`agent-workspace--roles-checked-now')."
  (interactive)
  (let* ((project (or project (agent-workspace-project) (user-error "Not in a project")))
         (agent-workspace--roles-checked (agent-workspace--roles-checked-now project))
         (key (agent-workspace--root project))
         (file (agent-workspace--crew-path project))
         (text (agent-workspace-crew-text project))
         (there (and (file-readable-p file)
                     (with-temp-buffer
                       (let ((coding-system-for-read 'utf-8)) (insert-file-contents file))
                       (buffer-string))))
         (seen (gethash key agent-workspace--crew-seen)))
    (remhash key agent-workspace--crew-timers)
    (cond
     ((or (not (agent-workspace--crew-written-p project))
          (equal text there)))
     ;; Changed on disk since it was read or written (by hand): kept, until
     ;; it's read again (gR), said once.
     ((and there seen (not (equal there seen)))
      (unless (gethash key agent-workspace--crew-stale-said)
        (puthash key t agent-workspace--crew-stale-said)
        (let ((said (format "%s was changed outside this Emacs: gR reads it (not written until then)"
                            (agent-workspace--crew-file-name))))
          (message "%s" said)
          (when (fboundp 'agent-workspace-room-post)
            (agent-workspace-room-post project :kind 'note :text said)))))
     (t
      (make-directory (file-name-directory file) t)
      (let ((coding-system-for-write 'utf-8-unix))
        (write-region text nil file nil 'silent))
      (puthash key text agent-workspace--crew-seen)))))

(defun agent-workspace--crew-save-soon (project)
  "PROJECT's crew.json written in a moment (changes in a burst: once)."
  (unless agent-workspace--crew-loading
    (let ((key (agent-workspace--root project)))
      (when-let* ((timer (gethash key agent-workspace--crew-timers)))
        (cancel-timer timer))
      (puthash key (run-at-time 0.5 nil #'agent-workspace-crew-save key) agent-workspace--crew-timers))))

(defun agent-workspace--crew-changed-h (agent what)
  "AGENT's WHAT changed: what crew.json holds, written.
In `agent-workspace-change-functions'."
  ;; An agent made: the crew running again, written again.
  (when (eq what 'created)
    (let ((project (agent-workspace-agent-project agent)))
      (remhash (agent-workspace--root project) agent-workspace--crew-closed)
      (unless agent-workspace--crew-loading
        (agent-workspace--crew-keep project agent))
      ;; Its name's: none of the project's forgotten any more (but one
      ;; made for one job: that one stays forgotten).
      (unless (agent-workspace-once-p agent)
        (agent-workspace--crew-removed-set project (agent-workspace-agent-name agent) nil))))
  ;; One of the project's crew file's forgotten: not started again here.
  (when (eq what 'forgotten)
    (let ((project (agent-workspace-agent-project agent)))
      (when (member (agent-workspace-agent-name agent) (agent-workspace--crew-project-names project))
        (agent-workspace--crew-removed-set project (agent-workspace-agent-name agent) t))))
  (when (or (memq what '(created renamed colour role settings loop favourite pinned hold borrowed forgotten))
            ;; A panel opened or closed; not one closing as its crew closes
            ;; (the agent out of it already): crew.json keeps what was open.
            (and (eq what 'panels)
                 (memq agent (agent-workspace-agents (agent-workspace-agent-project agent)))))
    (agent-workspace--crew-save-soon (agent-workspace-agent-project agent))))

(defun agent-workspace--crew-keep (project agent)
  "AGENT, just made, PROJECT's only agent:
its saved crew not running (no app started it), kept
\(`agent-workspace--crew-kept'): its other agents and its layout stay in
crew.json, started as its app opens."
  (when (equal (agent-workspace-agents project) (list agent))
    (let* ((crew (car (agent-workspace-crew-read project)))
           (others (seq-remove (lambda (entry) (equal (plist-get entry :name) (agent-workspace-agent-name agent)))
                               (plist-get crew :agents))))
      (puthash (agent-workspace--root project) (plist-get crew :left-out) agent-workspace--crew-left-out)
      (puthash (agent-workspace--root project) (plist-get crew :removed) agent-workspace--crew-removed)
      (agent-workspace--favourites-load project crew)
      (when (fboundp 'agent-workspace--monitors-load)
        (agent-workspace--monitors-load project crew))
      (agent-workspace--crew-settings-load project crew)
      (when others
        (puthash (agent-workspace--root project) (plist-put (copy-sequence crew) :agents others)
                 agent-workspace--crew-kept)))))

(defun agent-workspace--crew-state-h (agent old new)
  "AGENT put to sleep or woken (OLD or NEW `asleep'): crew.json written.
In `agent-workspace-state-change-functions'."
  (when (and (or (eq old 'asleep) (eq new 'asleep))
             (memq agent (agent-workspace-agents (agent-workspace-agent-project agent))))
    (agent-workspace--crew-save-soon (agent-workspace-agent-project agent))))

(defun agent-workspace--crew-layout-h (project)
  "PROJECT's app's selection changed: crew.json written.
In `agent-workspace-layout-functions'."
  (agent-workspace--crew-save-soon project))

(defun agent-workspace--crew-closing-h (project)
  "PROJECT's crew closing:
a write still to come, done now, before any agent stops (its panels
still open, in it); then nothing written for it (its app changing after,
still open) until an agent is made there again.  In
`agent-workspace-closing-functions'."
  (let ((key (agent-workspace--root project)))
    (when-let* ((timer (gethash key agent-workspace--crew-timers)))
      (cancel-timer timer)
      (agent-workspace-crew-save project))
    (remhash key agent-workspace--crew-timers)
    (remhash key agent-workspace--crew-kept)
    (remhash key agent-workspace--crew-removed)
    (puthash key t agent-workspace--crew-closed)))

(defun agent-workspace--crew-renamed-h (agent was)
  "AGENT renamed from WAS: WAS, one of the project crew file's, forgotten here.
Not started again as the crew opens; AGENT's new name is no longer one
forgotten.  In `agent-workspace-renamed-functions'."
  (let ((project (agent-workspace-agent-project agent)))
    (agent-workspace--crew-removed-set project (agent-workspace-agent-name agent) nil)
    (when (and (not (equal was (agent-workspace-agent-name agent)))
               (member was (agent-workspace--crew-project-names project)))
      (agent-workspace--crew-removed-set project was t))))

(defun agent-workspace--crew-removed (project)
  "The names of PROJECT's project crew file's agents forgotten here.
crew.json's \"removed\": (\"ken\"); read the first time asked (only
looked at)."
  (let* ((root (agent-workspace--root project))
         (removed (gethash root agent-workspace--crew-removed :unread)))
    (if (eq removed :unread)
        (puthash root (plist-get (car (agent-workspace-crew-read root t)) :removed) agent-workspace--crew-removed)
      removed)))

(defun agent-workspace--crew-removed-set (project name on)
  "NAME one of PROJECT's forgotten agents (ON non-nil), or not.
Kept in variable `agent-workspace--crew-removed', written with crew.json."
  (let ((removed (agent-workspace--crew-removed project)))
    (unless (eq (and on t) (and (member name removed) t))
      (puthash (agent-workspace--root project)
               (if on (append removed (list name)) (remove name removed))
               agent-workspace--crew-removed))))

(defun agent-workspace--crew-project-agents (project)
  "The agents PROJECT's project crew file has, as read, nil without one.
\(`agent-workspace-project-crew-file', only looked at)."
  (when-let* ((text (agent-workspace--crew-file-text (agent-workspace--project-crew-path project))))
    (plist-get (car (agent-workspace--crew-parse text agent-workspace-project-crew-file project t))
               :agents)))

(defun agent-workspace--crew-project-names (project)
  "The names of the agents PROJECT's project crew file has, nil without one.
\(\"ada\" \"ken\")."
  (mapcar (lambda (entry) (plist-get entry :name)) (agent-workspace--crew-project-agents project)))


;; ====== THE PROJECT'S CREW ======

(defconst agent-workspace--crew-project-kept '(:scaling :coordinator :starters)
  "The settings of a project's crew file that saving the crew there leaves.
Yours are this machine's.")

(defun agent-workspace--crew-project-setting (project package)
  "PROJECT's project crew file's settings' PACKAGE, as JSON has it, or :remove.
PACKAGE a keyword: :scaling.  As it is on disk now, an edit not read yet
and a mistake too; :remove, as `agent-workspace--crew-plist-with' takes it,
if it has none.  A user error if the file isn't JSON: what it says of
PACKAGE can't be kept."
  (let* ((text (agent-workspace--crew-file-text (agent-workspace--project-crew-path project)))
         (data (condition-case nil
                   (and text (agent-workspace--crew-json-as-is text))
                 (json-error (user-error "%s isn't JSON: mend it (or delete it), then save the crew again"
                                         agent-workspace-project-crew-file))))
         (settings (and (agent-workspace--crew-json-object-p data) (plist-get data :settings))))
    (if (and (agent-workspace--crew-json-object-p settings) (plist-member settings package))
        (plist-get settings package)
      :remove)))

(defun agent-workspace--crew-project-text (project)
  "PROJECT's crew as its project crew file's text, as jq . prints it.

PROJECT's crew as it is now, as its project crew file
\(`agent-workspace-project-crew-file') has it: crew.json's text
\(`agent-workspace-crew-text') with only the project's keys: its agents,
those scaling added left out unless they're pinned, without asleep,
panels, borrowed and hold, nor the role a worker has now, a pin only if
they have it; its favourites if they're a list (marked here, else the
project file's); its layout without selected and open; its settings, its
messages' as they are now, the others crew.json's over the project file's,
but those of `agent-workspace--crew-project-kept', as the project file has
them on disk
\(`agent-workspace--crew-project-setting'); no monitors, no removed."
  (let* ((root (agent-workspace--root project))
         (kept (gethash root agent-workspace--crew-kept))
         (entries (mapcar (lambda (entry)
                            (cl-loop for (key value) on entry by #'cddr
                                     unless (or (memq key '(:asleep :panels :scaled :borrowed :hold :hold_role))
                                                (and (eq key :role) (eq (plist-get entry :worker) t))
                                                (and (eq key :pinned) (not (eq value t))))
                                     append (list key value)))
                          (seq-remove (lambda (entry) (and (plist-get entry :scaled)
                                                           (not (eq (plist-get entry :pinned) t))))
                                      (agent-workspace--crew-entries project kept))))
         (names (mapcar (lambda (entry) (plist-get entry :name)) entries))
         (app (and (fboundp 'agent-workspace--app) (agent-workspace--app project)))
         (favourites (if (fboundp 'agent-workspace--favourite-list)
                         (agent-workspace--favourite-list project)
                       :lead))
         (settings (agent-workspace--crew-settings-full
                    project
                    (seq-reduce (lambda (settings package)
                                  (agent-workspace--crew-plist-with
                                   settings package (agent-workspace--crew-project-setting project package)))
                                agent-workspace--crew-project-kept
                                (agent-workspace--crew-settings-all project))
                    app (plist-get kept :messages))))
    (concat (agent-workspace--crew-json-pretty
             (append (list :version 2
                           :agents (vconcat entries))
                     (when (listp favourites)
                       (list :favourites (vconcat (seq-filter (lambda (name) (member name names)) favourites))))
                     (list :layout (cl-loop for (key value) on (agent-workspace--crew-layout
                                                                project app (plist-get kept :layout))
                                            by #'cddr
                                            unless (memq key '(:selected :open))
                                            append (list key value)))
                     (list :settings (agent-workspace--crew-json-printed settings))))
            "\n")))

(defun agent-workspace-crew-save-project (&optional project)
  "Save PROJECT's crew as it is now as its project's (default: this one's).

Save PROJECT's crew as it is now in its project crew file
\(`agent-workspace-project-crew-file', .agent-workspace/crew.json), for
you to commit: what a fresh clone's crew starts as, under each machine's
crew.json.  Only the project's keys: each agent's name, role, colour,
model, mode, effort, kind, loop and pin; the favourites; the layout's view,
activity and minimap; the settings, whether its agents may talk and the
sources off in them, but scaling's, the coordinator's and the starters',
left as that file has them (yours are this machine's).  Never its
agents' asleep, hold or panels, its monitors paused, its layout's
selected or open, nor the agents scaling added that you didn't pin.  Its
crew must run here.
crew.json's removed, the project's agents forgotten here, emptied: none
of them is in it now.  Return what it wrote: (:file FILE
:agents (\"ada\" \"ken\") :keys (\"agents\" \"layout\") :changed t)."
  (interactive)
  (let* ((project (or project (agent-workspace-project) (user-error "Not in a project")))
         (root (agent-workspace--root project))
         (file (agent-workspace--project-crew-path root)))
    (unless (and (agent-workspace-agents root) (agent-workspace--crew-written-p root))
      (user-error "No crew runs in %s to save: open its app (or make an agent), then save it"
                  (abbreviate-file-name (directory-file-name root))))
    (let* ((text (agent-workspace--crew-project-text root))
           (data (json-parse-string text :object-type 'plist))
           (changed (not (equal text (agent-workspace--crew-file-text file))))
           (scaled (mapcar #'agent-workspace-agent-name
                           (seq-filter (lambda (agent) (and (agent-workspace-scaled-p agent)
                                                            (not (agent-workspace-pinned-p agent))))
                                       (agent-workspace-agents root))))
           (keys (seq-filter (lambda (key) (plist-member data (intern (concat ":" key))))
                             '("agents" "favourites" "layout" "settings"))))
      (when changed
        (make-directory (file-name-directory file) t)
        (let ((coding-system-for-write 'utf-8-unix))
          (write-region text nil file nil 'silent)))
      (when (agent-workspace--crew-removed root)
        (puthash root nil agent-workspace--crew-removed)
        (agent-workspace--crew-save-soon root))
      (let ((names (mapcar (lambda (entry) (plist-get entry :name)) (append (plist-get data :agents) nil))))
        (message "%s" (if changed
                          (format "Saved as the project's crew in %s: %s%s; commit it"
                                  agent-workspace-project-crew-file
                                  (string-join (cons (format "%d agent%s (%s)" (length names)
                                                             (if (= (length names) 1) "" "s")
                                                             (string-join names ", "))
                                                     (cdr keys))
                                               ", ")
                                  (if scaled
                                      (format " (without %s, added by scaling)" (string-join scaled ", "))
                                    ""))
                        (format "%s holds the crew as it is already: nothing to commit"
                                agent-workspace-project-crew-file)))
        (list :file file :agents names :keys keys :changed changed)))))

;; ====== STARTING AGAIN ======

(defun agent-workspace--restore (project entry)
  "The agent ENTRY of PROJECT's crew.json, in its crew again:
fresh, in its worktree, its panels opened again there (looping, it takes
the next ready issue); asleep if it was, or if it loops and
`agent-workspace-loop' is nil (none opened; woken, it loops), or if its
role runs as many as it allows (said), or its crew is paused (but a
lead); stuck, saying why, if it can't start.  A worker, in the role it had
with the issue it held, if that's still one: it goes on with it."
  (let* ((name (plist-get entry :name))
         (worker (eq (plist-get entry :worker) t))
         (role (plist-get entry :role))
         (role (and (or (not worker) (assoc role (agent-workspace-roles project))) role))
         (max (plist-get (agent-workspace--project-role project role) :max))
         ;; Asleep as it was, or looping while loops wait for you.
         (asleep (or (plist-get entry :asleep) (and (plist-get entry :loop) (not agent-workspace-loop))))
         ;; Its crew paused: asleep until Resume.
         (asleep (or (agent-workspace--pause-restored project name role asleep) asleep))
         ;; As many of its role run as it allows: it stays asleep.
         (full (and max (not asleep) (>= (agent-workspace-role-count project role) max)))
         (agent (agent-workspace--make-agent
                 :name name :role role
                 :kind (let ((kind (plist-get entry :kind)))
                         (if (and kind (symbolp kind) (assq kind agent-workspace-kinds))
                             kind
                           (or (plist-get (funcall agent-workspace-role-function project role) :kind)
                               agent-workspace-kind)))
                 :kind-given (let ((kind (plist-get entry :kind)))
                               (and kind (symbolp kind) (assq kind agent-workspace-kinds) t))
                 :colour (or (plist-get entry :colour) (agent-workspace-free-colour project))
                 :model (plist-get entry :model) :mode (plist-get entry :mode)
                 ;; A worker's is its role's.
                 :effort (and (not worker) (plist-get entry :effort))
                 :project (agent-workspace--root project)
                 :loop (and (plist-get entry :loop) t)
                 :state (if (or asleep full) 'asleep 'waking)))
         (key (agent-workspace--root project))
         (dir (agent-workspace-worktree-directory key name)))
    (agent-workspace--worker-set agent worker)
    (agent-workspace--scaled-set agent (plist-get entry :scaled))
    (agent-workspace--pinned-set agent (plist-get entry :pinned))
    (agent-workspace--hold-set agent (and worker (plist-get entry :hold)) (plist-get entry :hold_role))
    (agent-workspace--borrow-restore agent (plist-get entry :borrowed))
    (puthash key (append (gethash key agent-workspace--crews) (list agent)) agent-workspace--crews)
    (agent-workspace--crew-lock-take key)
    (cond
     ((not (or worker (assoc role (agent-workspace-roles project))))
      (setf (agent-workspace-agent-state agent) 'stuck
            (agent-workspace-agent-error agent) (format "its role %s is gone" role)))
     ((and (file-exists-p (expand-file-name ".git" dir))
           (not (agent-workspace--making-in dir))
           (not (agent-workspace--removing-p project name dir)))
      (condition-case err
          (agent-workspace-worktree-ensure agent)
        (error (agent-workspace--restore-stuck agent (error-message-string err)))))
     (t
      ;; Made in the background, a checkout each.
      (agent-workspace--making-put agent dir)
      ;; Kept in crew.json meanwhile.
      (when (plist-get entry :panels)
        (puthash agent (plist-get entry :panels) agent-workspace--crew-panels))
      (agent-workspace--restore-make agent dir)))
    (agent-workspace--changed agent 'created)
    (when full
      (agent-workspace-room-post project :kind 'note :agent name
                                 :text (format "stays asleep: %d %s%s run already, as many as the role allows"
                                               max role (if (= max 1) "" "s"))))
    (unless (agent-workspace--making-p agent)
      (agent-workspace--restore-start agent (plist-get entry :panels)))
    agent))

(defun agent-workspace--restore-stuck (agent why)
  "AGENT, started again from crew.json, has no worktree, WHY: stuck, saying so."
  (setf (agent-workspace-agent-state agent) 'stuck
        (agent-workspace-agent-error agent) (concat "its worktree: " why)))

(defun agent-workspace--restore-start (agent panels)
  "AGENT, started again from crew.json, its worktree there: its session, PANELS.
Asleep or stuck: opened once it starts."
  (if (eq (agent-workspace-agent-state agent) 'waking)
      (agent-workspace--start-then agent (lambda (agent) (agent-workspace-open-panels agent panels)))
    (when panels
      (puthash agent panels agent-workspace--crew-panels))))

(defun agent-workspace--restore-make (agent dir)
  "AGENT, started again from crew.json, its worktree made in DIR, then started.
In the background, once the one its crew left there as it closed is made, or
one of its name, forgotten, is gone."
  (if (or (agent-workspace--making-in dir agent)
          (agent-workspace--removing-p (agent-workspace-agent-project agent) (agent-workspace-agent-name agent) dir))
      (run-at-time 0.05 nil #'agent-workspace--restore-make agent dir)
    (agent-workspace--worktree-make agent (lambda (why known) (agent-workspace--restore-made agent why known)))))

(defun agent-workspace--restore-made (agent why known)
  "AGENT's worktree, gone as Emacs started, made again, or not, WHY.
KNOWN: what git said of its project.  Out of its crew meanwhile: nothing
more of it (`agent-workspace--made-p')."
  (when (agent-workspace--made-p agent)
    (when why
      (agent-workspace--restore-stuck agent why)
      (agent-workspace--changed agent 'state))
    (when (eq (agent-workspace-agent-state agent) 'waking)
      (let ((agent-workspace--git-known known))
        ;; Its panels opened as it starts (`agent-workspace--crew-panels-h').
        (agent-workspace--start-then agent nil)))))

(defun agent-workspace--crew-panels-h (agent what)
  "AGENT's session started (WHAT: `session'; woken, restarted):
its panels from crew.json opened, if it was started again asleep or
stuck.  In `agent-workspace-change-functions'."
  (when-let* (((eq what 'session))
              (names (gethash agent agent-workspace--crew-panels)))
    (remhash agent agent-workspace--crew-panels)
    (agent-workspace-open-panels agent names)))


(defun agent-workspace--crew-start (project)
  "PROJECT's crew started again from its crew.json, if it has one: non-nil.
With agents running already, only if its saved crew was kept as they were
made (`agent-workspace--crew-kept'): its agents not running started beside
them.  Then the one-job agents it closed on told (once.el).  In
`agent-workspace-open-functions'."
  (prog1 (when (or (not (agent-workspace-agents project))
                   (gethash (agent-workspace--root project) agent-workspace--crew-kept))
           (remhash (agent-workspace--root project) agent-workspace--crew-kept)
           (agent-workspace--crew-start-from project))
    (agent-workspace--once-recover project)))

(defun agent-workspace--crew-start-from (project)
  "PROJECT's crew.json's agents not running started: non-nil if it had any;
its layout applied."
  (pcase-let* ((`(,crew . ,problems) (agent-workspace-crew-read project))
               (entries (seq-remove (lambda (entry) (agent-workspace-agent (plist-get entry :name) project))
                                    (plist-get crew :agents))))
    (dolist (problem problems)
      (display-warning 'agent-workspace problem))
    ;; Not a crew: kept as it is, for you to mend, until an agent is made.
    (when (and problems (not crew))
      (puthash (agent-workspace--root project) t agent-workspace--crew-closed))
    (when crew
      (puthash (agent-workspace--root project) (plist-get crew :left-out) agent-workspace--crew-left-out)
      (puthash (agent-workspace--root project) (plist-get crew :removed) agent-workspace--crew-removed))
    ;; Before any agent is in the crew: its stage in their order from its
    ;; first bar; its monitors paused before they start.
    (agent-workspace--favourites-load project crew)
    (when (fboundp 'agent-workspace--monitors-load)
      (agent-workspace--monitors-load project crew))
    (agent-workspace--crew-settings-load project crew)
    (agent-workspace--starters-check project)
    (agent-workspace--scaling-check project)
    (agent-workspace--steps-limit-check project)
    (when entries
      (let ((agent-workspace--crew-loading t))
        ;; All in the crew, its layout set (its talk switch), before any
        ;; starts: each told the whole crew, and how it talks.
        (agent-workspace--together (lambda () (agent-workspace--crew-start-entries project crew entries)))
        (when-let* ((app (agent-workspace--app project))
                    (layout (plist-get crew :layout))
                    (selected (agent-workspace-agent (plist-get layout :selected) project)))
          (setf (agent-workspace--app-selected app) selected
                (agent-workspace--app-open app) (and (plist-get layout :open) selected)))
        (when-let* ((app (agent-workspace--app project)))
          (agent-workspace--crew-activity-set app (plist-get (plist-get crew :layout) :activity))))
      t)))

(defun agent-workspace--crew-activity-set (app how)
  "APP's Activity panel as crew.json's layout says, HOW: open, full or folded.
Open: open on the stage, no agent's pane open; full: full size, the
stage's place (V); folded, or anything else: as it is.  Laid out as the
app is next."
  (when (memq how '(open full))
    (agent-workspace--fold-panels app)
    (puthash app t agent-workspace--activity-pane-opened)
    (setf (agent-workspace--app-open app) nil)
    (when (eq how 'full)
      (setf (agent-workspace--app-view app) 'activity))))

(defun agent-workspace--crew-start-entries (project crew entries)
  "PROJECT's crew.json's ENTRIES (agents of CREW, as read)
in its crew again, its layout's minimap, its talk switch and its sources
off set.  Those that looped with a role of their own, workers from now on."
  (pcase-let ((`(,entries . ,say) (agent-workspace--worker-entries-move project entries)))
    (dolist (entry entries)
      (agent-workspace--restore project entry))
    (when say
      (funcall say)
      ;; Written as they are now: said once.
      (let ((agent-workspace--crew-loading nil))
        (agent-workspace--crew-save-soon project))))
  (when-let* ((layout (plist-get crew :layout))
              ((plist-member layout :minimap))
              ((fboundp 'agent-workspace--minimap-set)))
    (agent-workspace--minimap-set project (plist-get layout :minimap)))
  (agent-workspace--crew-messages-apply project crew))

(defun agent-workspace--crew-messages-apply (project crew)
  "PROJECT's talk switch and its sources off as CREW, as read, says.
Each as it is where CREW doesn't say."
  (let ((messages (plist-get crew :messages)))
    (when (and (memq (plist-get messages :talk) '(off ask on))
               (fboundp 'agent-workspace--talk-set))
      (agent-workspace--talk-set project (plist-get messages :talk)))
    (when (and (plist-member messages :sources-off)
               (fboundp 'agent-workspace--inbox-set-sources-off))
      (agent-workspace--inbox-set-sources-off project (plist-get messages :sources-off)))))

(defun agent-workspace-crew-reload ()
  "Read crew.json again (after a hand edit):
an agent added there is started, one taken out forgotten (each asked
first); a colour changed applied, its panels as listed (opened, closed;
an asleep one's when it wakes), its pin, its hold, its loop turned off, or on
\(asked first); its favourites as it says (none said: its lead), its
monitors paused, whether its agents may talk, its sources off, and other
packages' settings (each changed told to
`agent-workspace-crew-setting-functions')."
  (interactive)
  (let* ((app (agent-workspace--here-or-error))
         (project (agent-workspace--app-project app)))
    (pcase-let ((`(,crew . ,problems) (agent-workspace-crew-read project)))
      (dolist (problem problems) (display-warning 'agent-workspace problem))
      (unless crew
        (user-error "No crew in %s or %s" agent-workspace-crew-file agent-workspace-project-crew-file))
      (puthash (agent-workspace--root project) (plist-get crew :left-out) agent-workspace--crew-left-out)
      (puthash (agent-workspace--root project) (plist-get crew :removed) agent-workspace--crew-removed)
      ;; Before its agents: the roles they may have.
      (agent-workspace--crew-settings-load project crew)
      (agent-workspace--starters-check project)
      (let ((entries (plist-get crew :agents))
            (agent-workspace--crew-loading t))
        (dolist (entry entries)
          (let ((agent (agent-workspace-agent (plist-get entry :name) project)))
            (cond
             ((not agent)
              (when (y-or-n-p (format "Start %s (%s), new in %s? " (plist-get entry :name) (or (plist-get entry :role) "worker")
                                       (agent-workspace--crew-file-name)))
                (pcase-let ((`((,entry) . ,say) (agent-workspace--worker-entries-move project (list entry))))
                  (agent-workspace--restore project entry)
                  (when say (funcall say)))))
             (t
              (when (and (plist-get entry :colour)
                         (not (equal (plist-get entry :colour) (agent-workspace-agent-colour agent))))
                (agent-workspace-recolour agent (plist-get entry :colour)))
              (agent-workspace--scaled-set agent (plist-get entry :scaled))
              (unless (agent-workspace-once-p agent)
                (agent-workspace-pin agent (plist-get entry :pinned)))
              (agent-workspace-hold agent (and (agent-workspace-worker-p agent) (plist-get entry :hold)))
              (let ((loop (and (plist-get entry :loop) t)))
                ;; Only a worker's goes on.
                (unless (or (eq loop (agent-workspace-agent-loop agent))
                            (and loop (not (agent-workspace-worker-p agent))))
                  (if (not loop)
                      (agent-workspace-loop-set agent nil)
                    (when (y-or-n-p (format "Turn %s's loop on, as %s says? " (agent-workspace-agent-name agent)
                                               (agent-workspace--crew-file-name)))
                      (condition-case err
                          (agent-workspace-loop-set agent t)
                        (user-error (message "%s" (error-message-string err))))))))
              (let ((panels (plist-get entry :panels)))
                (if (agent-workspace-live-p agent)
                    (unless (equal (sort (copy-sequence panels) #'string<)
                                   (agent-workspace-agent-panel-names agent))
                      (agent-workspace-set-panels agent panels))
                  (if panels
                      (puthash agent panels agent-workspace--crew-panels)
                    (remhash agent agent-workspace--crew-panels))))))))
        (dolist (agent (agent-workspace-agents project))
          (unless (or (agent-workspace-once-p agent)
                      (seq-find (lambda (entry) (equal (plist-get entry :name) (agent-workspace-agent-name agent))) entries))
            (when (y-or-n-p (format "Forget %s, gone from %s (its worktree kept)? " (agent-workspace-agent-name agent)
                                    (agent-workspace--crew-file-name)))
              (agent-workspace-forget agent 'keep)))))
      (when (agent-workspace--favourites-load project crew)
        (agent-workspace--favourites-redraw project))
      (when (fboundp 'agent-workspace--monitors-load)
        (agent-workspace--monitors-load project crew))
      (agent-workspace--crew-messages-apply project crew)
      (agent-workspace--scaling-check project)
      (agent-workspace--steps-limit-check project)
      (agent-workspace--crew-save-soon project))))


;; ====== OTHER PACKAGES' SETTINGS ======

(defun agent-workspace-crew-setting (project package key &optional default)
  "PROJECT's crew's setting KEY of PACKAGE (symbols), or DEFAULT.

PROJECT's crew's setting KEY of PACKAGE (symbols), kept in its crew.json
by package: with \"settings\": {\"telegram\": {\"threads\":
\"on-demand\"}}, (agent-workspace-crew-setting PROJECT \\='telegram
\\='threads \"per-agent\") is \"on-demand\"; else its project crew
file's (`agent-workspace-project-crew-file'); DEFAULT if neither says.
A string, a number or t as JSON has it; false and null nil, an array a
vector, an object a plist."
  (let ((settings (plist-get (agent-workspace--crew-settings-all project)
                             (agent-workspace--crew-setting-key package)))
        (key (agent-workspace--crew-setting-key key)))
    (if (plist-member settings key)
        (agent-workspace--crew-setting-lisp (plist-get settings key))
      default)))

(defun agent-workspace-crew-setting-set (project package key value)
  "Set PROJECT's crew's setting KEY of PACKAGE (symbols) to VALUE.

Set PROJECT's crew's setting KEY of PACKAGE (symbols) to VALUE, kept in
its crew.json: (agent-workspace-crew-setting-set PROJECT \\='telegram
\\='threads \"on-demand\") writes \"settings\": {\"telegram\":
{\"threads\": \"on-demand\"}}.  VALUE a string, a number, t, nil
\(false), a vector (an array) or a plist (an object).  Its crew running,
written as crew.json is (in a moment, if it changed); else at once, the
rest of the file as it was.  A change told to
`agent-workspace-crew-setting-functions'."
  (agent-workspace--crew-setting-change project package key (agent-workspace--crew-setting-json value)))

(defun agent-workspace-crew-setting-remove (project package key)
  "Remove PROJECT's crew's setting KEY of PACKAGE (symbols) from crew.json.
Its project crew file's again, else its default, written as
`agent-workspace-crew-setting-set' writes it; a package left without one
gone from crew.json's settings."
  (agent-workspace--crew-setting-change project package key :remove))

(defun agent-workspace--crew-settings (project)
  "PROJECT's crew's settings of other packages, as crew.json has them.
\(:telegram (:threads \"on-demand\")): its crew.json's, read the first
time (only looked at), its project crew file's with them
\(function `agent-workspace--crew-project-settings')."
  (let* ((root (agent-workspace--root project))
         (settings (gethash root agent-workspace--crew-settings :unread)))
    (if (eq settings :unread)
        (let ((crew (car (agent-workspace-crew-read root 'settings))))
          (puthash root (plist-get crew :project-settings) agent-workspace--crew-project-settings)
          (puthash root (plist-get crew :settings) agent-workspace--crew-settings))
      settings)))

(defun agent-workspace--crew-project-settings (project)
  "PROJECT's crew's settings of other packages, as its project file has them.
As function `agent-workspace--crew-settings' has crew.json's, read the
first time (only looked at)."
  (let* ((root (agent-workspace--root project))
         (settings (gethash root agent-workspace--crew-project-settings :unread)))
    (if (eq settings :unread)
        (puthash root (plist-get (car (agent-workspace-crew-read root 'settings)) :project-settings)
                 agent-workspace--crew-project-settings)
      settings)))

(defun agent-workspace--crew-settings-all (project)
  "PROJECT's crew's settings, crew.json's over its project file's.

PROJECT's crew's settings of other packages, crew.json's over its
project crew file's, by package then key: crew.json's (:telegram
\(:threads \"on-demand\")) over (:telegram (:threads \"per-agent\"
:pin t)) is (:telegram (:threads \"on-demand\" :pin t))."
  (let ((mine (agent-workspace--crew-settings project))
        (ours (agent-workspace--crew-project-settings project)))
    (append (cl-loop for (package values) on mine by #'cddr
                     append (list package
                                  (append values
                                          (cl-loop for (key value) on (plist-get ours package) by #'cddr
                                                   unless (plist-member values key)
                                                   append (list key value)))))
            (cl-loop for (package values) on ours by #'cddr
                     unless (plist-member mine package)
                     append (list package values)))))

(defun agent-workspace--crew-settings-load (project crew)
  "PROJECT's crew's settings as CREW (its crew.json, as read) has them.
Its project crew file's too (CREW's :project-settings).  Each that
changed since they were last read told to
`agent-workspace-crew-setting-functions'."
  (let* ((root (agent-workspace--root project))
         (old (unless (eq (gethash root agent-workspace--crew-settings :unread) :unread)
                (list (agent-workspace--crew-settings-all root)))))
    (puthash root (plist-get crew :settings) agent-workspace--crew-settings)
    (puthash root (plist-get crew :project-settings) agent-workspace--crew-project-settings)
    ;; Never read: nobody asked, nothing to tell.
    (when old
      (agent-workspace--crew-settings-tell root (car old) (agent-workspace--crew-settings-all root)))))

(defun agent-workspace--crew-settings-tell (project old new)
  "Each of PROJECT's crew's settings that OLD and NEW differ in, told.
To `agent-workspace-crew-setting-functions'; OLD and NEW as JSON has
them (`agent-workspace--crew-settings-all')."
  (let ((pairs nil))
    (dolist (settings (list old new))
      (cl-loop for (package values) on settings by #'cddr
               do (cl-loop for (key) on values by #'cddr
                           do (cl-pushnew (cons package key) pairs :test #'equal))))
    (cl-flet ((said (settings pair)
                ;; (VALUE), or nil if it doesn't say.
                (when-let* ((tail (plist-member (plist-get settings (car pair)) (cdr pair))))
                  (list (cadr tail))))
              (named (keyword)
                (intern (substring (symbol-name keyword) 1))))
      (dolist (pair (nreverse pairs))
        (unless (equal (said old pair) (said new pair))
          (agent-workspace--run-hook agent-workspace--crew-setting-handlers 'agent-workspace-crew-setting-functions
                                     project (named (car pair)) (named (cdr pair))))))))

(defun agent-workspace--crew-setting-key (name)
  "NAME, a symbol (`telegram'), as crew.json's settings have it: :telegram."
  (if (keywordp name) name (intern (concat ":" (symbol-name name)))))

(defun agent-workspace--crew-setting-lisp (value)
  "VALUE, JSON as it is, as `agent-workspace-crew-setting' gives it:
false, null and {} nil, an array a vector, an object a plist.
\(:a [:false :null]) is (:a [nil nil])."
  (cond ((memq value '(:false :null)) nil)
        ((vectorp value) (vconcat (mapcar #'agent-workspace--crew-setting-lisp value)))
        ((and (consp value) (keywordp (car value)))
         (cl-loop for (key element) on value by #'cddr
                  append (list key (agent-workspace--crew-setting-lisp element))))
        (t value)))

(defun agent-workspace--crew-setting-json (value)
  "VALUE, as `agent-workspace-crew-setting-set' takes it, as JSON as it is.
nil and :false false, a vector an array, a plist an object; a string, a
number or t as they are.  A user error for what JSON doesn't have (a
list, a symbol)."
  (cond ((memq value '(nil :false)) :false)
        ((or (eq value t) (stringp value) (numberp value)) value)
        ((vectorp value) (vconcat (mapcar #'agent-workspace--crew-setting-json value)))
        ((and (consp value) (proper-list-p value) (cl-evenp (length value))
              (cl-loop for key in value by #'cddr always (keywordp key)))
         (cl-loop for (key element) on value by #'cddr
                  append (list key (agent-workspace--crew-setting-json element))))
        (t (user-error "A crew's setting is a string, a number, t, nil, a vector or a plist: not %S"
                       value))))

(defun agent-workspace--crew-plist-with (plist key value)
  "PLIST, a copy, with KEY VALUE (last, if new); without KEY if VALUE is :remove."
  (cond ((eq value :remove)
         (cl-loop for (k v) on plist by #'cddr unless (eq k key) append (list k v)))
        ((plist-member plist key)
         (cl-loop for (k v) on plist by #'cddr append (list k (if (eq k key) value v))))
        (t (append plist (list key value)))))

(defun agent-workspace--crew-settings-others (settings)
  "SETTINGS (as crew.json has them) without its messages' talk and sources_off.
Those are the crew's own, kept by its parts (messages.el, inbox.el)."
  (agent-workspace--crew-plist-with
   settings :messages
   (or (cl-loop for (key value) on (plist-get settings :messages) by #'cddr
                unless (memq key '(:talk :sources_off)) append (list key value))
       :remove)))

(defun agent-workspace--crew-messages-moved (data)
  "DATA, a crew file as JSON has it, with talk and sources_off in its settings.
An older file's, in its layout, moved to its settings' messages, but one
that's there already and right."
  (let* ((layout (plist-get data :layout))
         (layout (and (consp layout) (keywordp (car layout)) layout))
         (settings (agent-workspace--crew-settings-read (plist-get data :settings) #'ignore))
         (there (agent-workspace--crew-messages-read
                 (agent-workspace--crew-setting-lisp (plist-get settings :messages)) "" #'ignore)))
    (pcase-dolist (`(,key . ,read) '((:talk . :talk) (:sources_off . :sources-off)))
      (when (plist-member layout key)
        (unless (plist-member there read)
          (setq settings (agent-workspace--crew-settings-with settings :messages key (plist-get layout key))))
        (setq layout (agent-workspace--crew-plist-with layout key :remove)
              data (agent-workspace--crew-plist-with
                    (agent-workspace--crew-plist-with data :layout layout) :settings settings))))
    data))

(defun agent-workspace--crew-settings-with (settings package key value)
  "SETTINGS (as crew.json has them) with PACKAGE's KEY VALUE (keywords).
VALUE as JSON has it; :remove, without it (PACKAGE gone with its last)."
  (let ((values (plist-get settings package)))
    (if (and (eq value :remove) (not (plist-member values key)))
        settings
      (agent-workspace--crew-plist-with
       settings package (or (agent-workspace--crew-plist-with values key value) :remove)))))

(defun agent-workspace--crew-setting-change (project package key value)
  "PROJECT's crew's setting KEY of PACKAGE (symbols) now VALUE.
VALUE as JSON has it, or :remove.  Its crew running: kept with it,
crew.json written in a moment; else crew.json's settings changed now
\(`agent-workspace--crew-settings-write').  Each change told to
`agent-workspace-crew-setting-functions'."
  (let* ((root (agent-workspace--root project))
         (package (agent-workspace--crew-setting-key package))
         (key (agent-workspace--crew-setting-key key))
         (mine (agent-workspace--crew-settings root))
         (old (agent-workspace--crew-settings-all root)))
    (if (agent-workspace--crew-written-p root)
        (let ((new (agent-workspace--crew-settings-with mine package key value)))
          (unless (equal new mine)
            (puthash root new agent-workspace--crew-settings)
            (agent-workspace--crew-save-soon root)))
      (agent-workspace--crew-settings-write root package key value))
    (agent-workspace--crew-settings-tell root old (agent-workspace--crew-settings-all root))))

(defun agent-workspace--crew-settings-write (project package key value)
  "PROJECT's crew.json's settings with PACKAGE's KEY VALUE, written now.

PROJECT's crew.json's settings with PACKAGE's KEY VALUE (keywords; VALUE
as JSON has it, or :remove), written now, the rest of it as it was (an
older file's talk and sources_off moved from its layout): its
crew isn't running here, or was closed (crew.json not written as it
changes).  Without one, one made, no agents in it.  A user error if it
isn't a crew, or its crew runs in another Emacs."
  (agent-workspace--crew-lock-check project)
  (let* ((root (agent-workspace--root project))
         (file (agent-workspace--crew-path root))
         (there (and (file-readable-p file)
                     (with-temp-buffer
                       (let ((coding-system-for-read 'utf-8)) (insert-file-contents file))
                       (buffer-string))))
         (data (if there
                   (condition-case nil (agent-workspace--crew-json-as-is there) (json-error nil))
                 (list :version 2 :agents []))))
    (unless (and (consp data) (keywordp (car data)) (vectorp (plist-get data :agents)))
      (user-error "%s isn't a crew: mend it, then set %s's %s again" file
                  (substring (symbol-name package) 1) (substring (symbol-name key) 1)))
    (let* ((data (agent-workspace--crew-messages-moved data))
           (settings (agent-workspace--crew-settings-read (plist-get data :settings) #'ignore))
           (new (agent-workspace--crew-settings-with settings package key value)))
      (unless (equal new (plist-get data :settings))
        (let ((text (concat (agent-workspace--crew-json-pretty
                             (agent-workspace--crew-json-printed
                              (agent-workspace--crew-plist-with data :settings (or new :remove))))
                            "\n")))
          (make-directory (file-name-directory file) t)
          (let ((coding-system-for-write 'utf-8-unix))
            (write-region text nil file nil 'silent))
          ;; As this Emacs last read or wrote it: as written now.
          (when (and there (equal there (gethash root agent-workspace--crew-seen)))
            (puthash root text agent-workspace--crew-seen))))
      (puthash root (agent-workspace--crew-settings-others new) agent-workspace--crew-settings))))

(provide 'agent-workspace-saved)

;;; agent-workspace-saved.el ends here
