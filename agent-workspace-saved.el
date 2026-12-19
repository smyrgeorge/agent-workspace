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
;;         "unstick"
;;       ]
;;     },
;;     "layout": {
;;       "view": "stage",
;;       ...
;;       "sources_off": []
;;     },
;;     "settings": {
;;       "telegram": {
;;         "threads": "on-demand"
;;       }
;;     }
;;   }
;;
;; What each agent is (its name, role, colour; its model and mode when not its
;; role's; whether it's asleep; whether it loops (loops.el); its kind when not
;; Claude Code; its open panels, by name, never their data), the favourites
;; (favourites.el: their names in the order marked, only once one was marked
;; or unmarked; no key, its lead), the monitors paused (monitors.el: no key,
;; none), the layout, and other packages' settings for the crew, by package
;; (`agent-workspace-crew-setting', -set: read with the rest, written back
;; as they are, never evaluated; set while the crew doesn't run, or once it
;; closed, written at once, the rest of the file as it was); never its
;; session, its state, its issue or its branch (its worktree keeps the one it's on:
;; worktree.el).  Written when the crew changes
;; (debounced), in a stable order (role order, then name), only if it
;; differs (any JSON read: an older file, one agent a line, too); its crew
;; closing leaves it as it was (written first, before any agent stops and
;; its panels close).  When the app opens with no
;; crew running, every agent in it starts again, fresh, in its worktree, with
;; its role as it is now, its panels opened again there; asleep ones stay
;; asleep, looping ones take the next ready issue (with `agent-workspace-loop'
;; nil they're asleep: reopening never starts work by itself; woken, they
;; loop); the others wait for you.  An agent made while it doesn't run
;; (M-x, cmd, Lisp: no app) is written beside them, the rest kept as it was,
;; and they start beside it as the app opens.  One that can't start is stuck,
;; saying why; the others start.  A wrong agent is left out, said by its place
;; and name; a file that isn't JSON, or not a crew, is said, nothing starts,
;; and it's kept as it is (for you to mend) until an agent is made.  Read
;; again by hand (gR): it asks before starting or stopping one, or turning a
;; loop on.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(defvar agent-workspace--crew-reading)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--inbox-set-sources-off "agent-workspace-inbox")
(declare-function agent-workspace--minimap-set "agent-workspace-minimap")
(declare-function agent-workspace--project-role "agent-workspace-roles")
(declare-function agent-workspace--talk-set "agent-workspace-messages")
(declare-function agent-workspace-agent-panel-names "agent-workspace-panels")
(declare-function agent-workspace-loop-set "agent-workspace-loops")
(declare-function agent-workspace-open-panels "agent-workspace-panels")
(declare-function agent-workspace-role-count "agent-workspace-roles")
(declare-function agent-workspace-roles "agent-workspace-roles")
(declare-function agent-workspace-room-post "agent-workspace-room")
(declare-function agent-workspace-set-panels "agent-workspace-panels")
(declare-function agent-workspace-worktree-ensure "agent-workspace-worktree")
(declare-function agent-workspace--favourites-load "agent-workspace-favourites")
(declare-function agent-workspace--favourites-redraw "agent-workspace-favourites")
(declare-function agent-workspace--favourites-saved "agent-workspace-favourites")
(declare-function agent-workspace--monitors-load "agent-workspace-monitors")
(declare-function agent-workspace--monitors-paused "agent-workspace-monitors")
(defvar agent-workspace-kinds)

;; ====== VARIABLES ======

;; agent-workspace.el's.
(defvar agent-workspace-kind)
(defvar agent-workspace-loop)

(defcustom agent-workspace-crew-file ".agent-shell/agent-workspace/crew.json"
  "The crew's configuration, in its project (per machine, not committed)."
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
  "Read PROJECT's crew.json (JSON, never evaluated):
\(CREW . PROBLEMS), CREW a plist (:agents, a list of agent plists that
are right, :favourites if it says, a list of names, :paused-monitors,
the monitors paused, :layout) as the code
takes them (symbols where it takes
symbols, false and null nil); its :settings, other packages', as JSON
has them (`agent-workspace--crew-json-as-is': written back unchanged,
`agent-workspace-crew-setting' reads one); nil without a file or with
one that isn't JSON or isn't a crew; PROBLEMS, each \"crew.json:
what\". An agent entry
that's wrong is left out, said by its place and name. PEEK: only looked
at, not as this Emacs reading it (`agent-workspace--crew-seen': one
changed by hand still isn't written)."
  (let ((file (agent-workspace--crew-path project)))
    (when (file-readable-p file)
      (let* ((problems nil)
             (agents nil)
             (left-out nil)
             (favourites nil)
             (paused nil)
             (layout nil)
             (settings nil)
             ;; Not JSON: t, or the line where it isn't.
             (not-json nil)
             (text (with-temp-buffer
                     (let ((coding-system-for-read 'utf-8)) (insert-file-contents file))
                     (buffer-string)))
             (data (condition-case err
                       (json-parse-string text :object-type 'plist :array-type 'array
                                          :null-object nil :false-object nil)
                     ;; Its line the first number said: (LINE COLUMN
                     ;; POSITION), Emacs 29's (MESSAGE SOURCE LINE ...).
                     (json-error (setq not-json (or (seq-find #'integerp (cdr err)) t)) nil))))
        (unless peek
          (puthash (agent-workspace--root project) text agent-workspace--crew-seen)
          (remhash (agent-workspace--root project) agent-workspace--crew-stale-said))
        (cl-flet ((problem (format &rest args)
                    (push (concat (agent-workspace--crew-file-name) ": " (apply #'format format args)) problems)))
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
                     unless (memq key '(:version :agents :favourites :monitors :layout :settings))
                     do (problem "unknown key %s: ignored"
                                 (agent-workspace--crew-json (substring (symbol-name key) 1))))
            (seq-do-indexed
             (lambda (entry i)
               (let ((why (let ((agent-workspace--crew-reading project))
                            (agent-workspace--crew-entry-problem entry agents)))
                     (name (and (consp entry) (plist-get entry :name))))
                 (if why
                     (progn
                       (problem "agent %d%s: %s: left out" (1+ i)
                                (if (agent-workspace-name-valid-p name) (format " (%s)" name) "")
                                why)
                       (push entry left-out))
                   (push (agent-workspace--crew-entry-read entry) agents))))
             (plist-get data :agents))
            ;; Said, even empty: exactly those (an older file's none: its lead).
            (when (plist-member data :favourites)
              (let ((json (plist-get data :favourites)))
                (if (and (vectorp json) (seq-every-p #'agent-workspace-name-valid-p json))
                    (setq favourites (list :favourites (delete-dups (append json nil))))
                  (problem "its favourites %s aren't a list of agents' names: ignored"
                           (agent-workspace--crew-json json)))))
            (when-let* ((json (plist-get data :monitors)))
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
            (let ((json (plist-get data :layout)))
              (cond ((null json))
                    ((not (and (consp json) (keywordp (car json))))
                     (problem "its layout isn't an object: ignored"))
                    (t (setq layout (agent-workspace--crew-layout-read json #'problem)))))
            ;; Read again as it is (false and null kept apart from {}), to
            ;; be written back unchanged.
            (when (plist-member data :settings)
              (setq settings (list :settings (agent-workspace--crew-settings-read
                                              (plist-get (agent-workspace--crew-json-as-is text) :settings)
                                              #'problem)))))))
        (cons (unless (eq layout :wrong)
                (append (list :agents (nreverse agents) :layout layout)
                        favourites
                        paused
                        settings
                        (and left-out (list :left-out (nreverse left-out)))))
              (nreverse problems))))))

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
                                     '(:asleep :loop)))))
    (cond ((not (and (consp entry) (keywordp (car entry))))
           "an agent is an object: {\"name\": ..., \"role\": ...}")
          ((not (agent-workspace-name-valid-p name))
           (format "not a name: %s" (funcall shown name)))
          ((seq-find (lambda (other) (equal (plist-get other :name) name)) before)
           "its name twice")
          ((not (stringp (plist-get entry :role))) "no role")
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
          (not-boolean
           (format "its %s %s isn't true or false" (substring (symbol-name not-boolean) 1)
                   (funcall shown (plist-get entry not-boolean))))
          ((let ((panels (plist-get entry :panels)))
             (not (and (or (null panels) (vectorp panels))
                       (seq-every-p (lambda (name) (and (stringp name) (not (string-empty-p name)))) panels))))
           (format "its panels %s aren't a list of names" (funcall shown (plist-get entry :panels)))))))

(defun agent-workspace--crew-entry-read (entry)
  "ENTRY, a right agent of crew.json, as the code takes it:
only what it says (nothing false or null), its kind a symbol, its panels
a list."
  (cl-loop for key in '(:name :role :colour :model :mode :asleep :loop :kind :panels)
           for value = (plist-get entry key)
           when (and value (not (equal value [])))
           append (list key (pcase key
                              (:kind (intern value))
                              (:panels (append value nil))
                              (_ value)))))

(defun agent-workspace--crew-layout-read (layout problem)
  "LAYOUT, crew.json's, as the code takes it:
view, activity, talk and an older file's room symbols, sources_off an
alist ((SOURCE . TARGET)...) under :sources-off; PROBLEM, a function as
`format', said of what's wrong (left out)."
  (cl-loop for (key value) on layout by #'cddr
           append (pcase key
                    ((or :view :activity :room :talk)
                     (if (stringp value)
                         (list key (intern value))
                       (funcall problem "its layout's %s %s isn't a name: ignored"
                                (substring (symbol-name key) 1) (agent-workspace--crew-json value))
                       nil))
                    (:sources_off
                     (if (and (or (null value) (vectorp value))
                              (seq-every-p (lambda (pair)
                                             (and (vectorp pair) (= (length pair) 2)
                                                  (stringp (aref pair 0)) (stringp (aref pair 1))))
                                           value))
                         (list :sources-off (mapcar (lambda (pair) (cons (aref pair 0) (aref pair 1))) value))
                       (funcall problem "its layout's sources_off %s isn't a list of [source, target]: ignored"
                                (agent-workspace--crew-json value))
                       nil))
                    (_ (list key value)))))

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

(defun agent-workspace--crew-entry (agent)
  "AGENT as crew.json has it, for `agent-workspace--crew-json':
only what isn't its role's."
  (let ((role (agent-workspace-role agent)))
    (append (list :name (agent-workspace-agent-name agent)
                  :role (agent-workspace-agent-role agent)
                  :colour (agent-workspace-agent-colour agent))
            (let ((model (agent-workspace-agent-model agent)))
              (and model (not (equal model (plist-get role :model))) (list :model model)))
            ;; Its own mode, unless it's the one it would have anyway.
            (let ((mode (agent-workspace-agent-mode agent)))
              (and mode (not (equal mode (agent-workspace-role-mode role (agent-workspace-agent-kind agent))))
                   (list :mode mode)))
            (and (eq (agent-workspace-agent-state agent) 'asleep) (list :asleep t))
            (and (agent-workspace-agent-loop agent) (list :loop t))
            ;; One given it, not the one its role would have (its kind:,
            ;; else agent-workspace-kind): said, so it starts again as it
            ;; was; else its role's, following it.
            (when (and (agent-workspace-agent-kind-given agent)
                       (not (eq (agent-workspace-agent-kind agent) (or (plist-get role :kind) agent-workspace-kind))))
              (list :kind (symbol-name (agent-workspace-agent-kind agent))))
            (let ((panels (or (agent-workspace-agent-panel-names agent)
                              (gethash agent agent-workspace--crew-panels))))
              (and panels (list :panels (vconcat panels)))))))

(defun agent-workspace--crew-kept-entry (entry)
  "ENTRY, an agent of a kept crew as `agent-workspace-crew-read' read it.

ENTRY, an agent of a kept crew as `agent-workspace-crew-read' read it, as
crew.json has it again, for `agent-workspace--crew-json'."
  (cl-loop for (key value) on entry by #'cddr
           append (list key (pcase key
                              (:kind (symbol-name value))
                              (:panels (vconcat value))
                              (_ value)))))

(defun agent-workspace--crew-layout (project app kept)
  "PROJECT's layout as crew.json has it: its APP's;
with no app, KEPT's (a kept crew's layout, as read) where it says."
  (let* ((selected (and app (agent-workspace--app-selected app)))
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
                                  :false)
                       ;; As it says, even while agents may not talk.
                       :talk (symbol-name (if (fboundp 'agent-workspace--talk-switch)
                                              (agent-workspace--talk-switch project)
                                            'on))
                       :sources_off (vconcat (mapcar (lambda (pair) (vector (car pair) (cdr pair)))
                                                     (and (fboundp 'agent-workspace-inbox-sources-off)
                                                          (agent-workspace-inbox-sources-off project)))))))
    (when-let* (((not app))
                (saved kept))
      (when (stringp (plist-get saved :selected))
        (setq layout (plist-put layout :selected (plist-get saved :selected))))
      (dolist (key '(:open :minimap))
        (when (plist-member saved key)
          (setq layout (plist-put layout key (if (plist-get saved key) t :false)))))
      (when (memq (plist-get saved :activity) '(open folded full))
        (setq layout (plist-put layout :activity (symbol-name (plist-get saved :activity)))))
      (when (memq (plist-get saved :talk) '(off ask on))
        (setq layout (plist-put layout :talk (symbol-name (plist-get saved :talk)))))
      (when (plist-member saved :sources-off)
        (setq layout (plist-put layout :sources_off
                                (vconcat (mapcar (lambda (pair) (vector (car pair) (cdr pair)))
                                                 (plist-get saved :sources-off)))))))
    layout))

(defun agent-workspace-crew-text (project)
  "PROJECT's crew as crew.json's text, as jq .
prints it; with a kept crew (`agent-workspace--crew-kept'), its agents
not running too."
  (let* ((roles (mapcar #'car (agent-workspace-roles project)))
         (kept (gethash (agent-workspace--root project) agent-workspace--crew-kept))
         (running (agent-workspace-agents project))
         (entries (append (mapcar #'agent-workspace--crew-entry running)
                          (mapcar #'agent-workspace--crew-kept-entry
                                  (seq-remove (lambda (entry) (agent-workspace-agent (plist-get entry :name) project))
                                              (plist-get kept :agents)))))
         (entries (seq-sort (lambda (a b)
                              (let ((ra (or (cl-position (plist-get a :role) roles :test #'equal) 99))
                                    (rb (or (cl-position (plist-get b :role) roles :test #'equal) 99)))
                                (if (= ra rb)
                                    (string< (plist-get a :name) (plist-get b :name))
                                  (< ra rb))))
                            entries))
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
                     ;; Other packages', as they are.
                     (when-let* ((settings (agent-workspace--crew-settings project)))
                       (list :settings (agent-workspace--crew-json-printed settings)))))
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
\((NAME . ROLE)...), the agents running, then those of its saved crew not
running (`agent-workspace-crew-saved')."
  (append (mapcar (lambda (agent) (cons (agent-workspace-agent-name agent) (agent-workspace-agent-role agent)))
                  (agent-workspace-agents project))
          (mapcar (lambda (entry) (cons (plist-get entry :name) (plist-get entry :role)))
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
is made there again): crew.json keeps it as it was."
  (interactive)
  (let* ((project (or project (agent-workspace-project) (user-error "Not in a project")))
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
        (agent-workspace--crew-keep project agent))))
  (when (or (memq what '(created renamed colour role settings loop favourite forgotten))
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
    (puthash key t agent-workspace--crew-closed)))


;; ====== STARTING AGAIN ======

(defun agent-workspace--restore (project entry)
  "The agent ENTRY of PROJECT's crew.json, in its crew again:
fresh, in its worktree, its panels opened again there (looping, it takes
the next ready issue); asleep if it was, or if it loops and
`agent-workspace-loop' is nil (none opened; woken, it loops), or if its
role runs as many as it allows (said); stuck, saying why, if it can't
start."
  (let* ((name (plist-get entry :name))
         (role (plist-get entry :role))
         (max (plist-get (agent-workspace--project-role project role) :max))
         ;; Asleep as it was, or looping while loops wait for you.
         (asleep (or (plist-get entry :asleep) (and (plist-get entry :loop) (not agent-workspace-loop))))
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
                 :project (agent-workspace--root project)
                 :loop (and (plist-get entry :loop) t)
                 :state (if (or asleep full) 'asleep 'waking)))
         (key (agent-workspace--root project)))
    (puthash key (append (gethash key agent-workspace--crews) (list agent)) agent-workspace--crews)
    (agent-workspace--crew-lock-take key)
    (cond
     ((not (assoc role (agent-workspace-roles project)))
      (setf (agent-workspace-agent-state agent) 'stuck
            (agent-workspace-agent-error agent) (format "its role %s is gone" role)))
     ((condition-case err
          (progn (agent-workspace-worktree-ensure agent) nil)
        (error (setf (agent-workspace-agent-state agent) 'stuck
                     (agent-workspace-agent-error agent) (concat "its worktree: " (error-message-string err)))
               t))))
    (agent-workspace--changed agent 'created)
    (when full
      (agent-workspace-room-post project :kind 'note :agent name
                                 :text (format "stays asleep: %d %s%s run already, as many as the role allows"
                                               max role (if (= max 1) "" "s"))))
    (if (eq (agent-workspace-agent-state agent) 'waking)
        (agent-workspace--start-then
         agent (lambda (agent) (agent-workspace-open-panels agent (plist-get entry :panels))))
      ;; Asleep or stuck: opened once it starts.
      (when (plist-get entry :panels)
        (puthash agent (plist-get entry :panels) agent-workspace--crew-panels)))
    agent))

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
them.  In `agent-workspace-open-functions'."
  (when (or (not (agent-workspace-agents project))
            (gethash (agent-workspace--root project) agent-workspace--crew-kept))
    (remhash (agent-workspace--root project) agent-workspace--crew-kept)
    (agent-workspace--crew-start-from project)))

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
      (puthash (agent-workspace--root project) (plist-get crew :left-out) agent-workspace--crew-left-out))
    ;; Before any agent is in the crew: its stage in their order from its
    ;; first bar; its monitors paused before they start.
    (agent-workspace--favourites-load project crew)
    (when (fboundp 'agent-workspace--monitors-load)
      (agent-workspace--monitors-load project crew))
    (agent-workspace--crew-settings-load project crew)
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
    (puthash app t agent-workspace--activity-pane-opened)
    (remhash app agent-workspace--pulse-opened)
    (remhash app agent-workspace--monitors-opened)
    (setf (agent-workspace--app-open app) nil)
    (when (eq how 'full)
      (setf (agent-workspace--app-view app) 'activity))))

(defun agent-workspace--crew-start-entries (project crew entries)
  "PROJECT's crew.json's ENTRIES (agents of CREW, as read)
in its crew again, its layout's minimap, talk switch and sources off
set."
  (dolist (entry entries)
    (agent-workspace--restore project entry))
  (when-let* ((layout (plist-get crew :layout))
              ((plist-member layout :minimap))
              ((fboundp 'agent-workspace--minimap-set)))
    (agent-workspace--minimap-set project (plist-get layout :minimap)))
  (when-let* ((layout (plist-get crew :layout))
              ((memq (plist-get layout :talk) '(off ask on)))
              ((fboundp 'agent-workspace--talk-set)))
    (agent-workspace--talk-set project (plist-get layout :talk)))
  (when-let* ((layout (plist-get crew :layout))
              (off (plist-get layout :sources-off))
              ((and (proper-list-p off)
                    (seq-every-p (lambda (pair) (and (consp pair) (stringp (car pair)) (stringp (cdr pair))))
                                 off)))
              ((fboundp 'agent-workspace--inbox-set-sources-off)))
    (agent-workspace--inbox-set-sources-off project off)))


(defun agent-workspace-crew-reload ()
  "Read crew.json again (after a hand edit):
an agent added there is started, one taken out forgotten (each asked
first); a colour changed applied, its panels as listed (opened, closed;
an asleep one's when it wakes), its loop turned off, or on (asked
first); its favourites as it says (none said: its lead), its
monitors paused, and other packages' settings (each changed told to
`agent-workspace-crew-setting-functions')."
  (interactive)
  (let* ((app (agent-workspace--here-or-error))
         (project (agent-workspace--app-project app)))
    (pcase-let ((`(,crew . ,problems) (agent-workspace-crew-read project)))
      (dolist (problem problems) (display-warning 'agent-workspace problem))
      (unless crew (user-error "No crew in %s" agent-workspace-crew-file))
      (puthash (agent-workspace--root project) (plist-get crew :left-out) agent-workspace--crew-left-out)
      (let ((entries (plist-get crew :agents))
            (agent-workspace--crew-loading t))
        (dolist (entry entries)
          (let ((agent (agent-workspace-agent (plist-get entry :name) project)))
            (cond
             ((not agent)
              (when (y-or-n-p (format "Start %s (%s), new in %s? " (plist-get entry :name) (plist-get entry :role)
                                       (agent-workspace--crew-file-name)))
                (agent-workspace--restore project entry)))
             (t
              (when (and (plist-get entry :colour)
                         (not (equal (plist-get entry :colour) (agent-workspace-agent-colour agent))))
                (agent-workspace-recolour agent (plist-get entry :colour)))
              (let ((loop (and (plist-get entry :loop) t)))
                (unless (eq loop (agent-workspace-agent-loop agent))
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
          (unless (seq-find (lambda (entry) (equal (plist-get entry :name) (agent-workspace-agent-name agent))) entries)
            (when (y-or-n-p (format "Forget %s, gone from %s (its worktree kept)? " (agent-workspace-agent-name agent)
                                    (agent-workspace--crew-file-name)))
              (agent-workspace-forget agent 'keep)))))
      (when (agent-workspace--favourites-load project crew)
        (agent-workspace--favourites-redraw project))
      (when (fboundp 'agent-workspace--monitors-load)
        (agent-workspace--monitors-load project crew))
      (agent-workspace--crew-settings-load project crew)
      (agent-workspace--crew-save-soon project))))


;; ====== OTHER PACKAGES' SETTINGS ======

(defun agent-workspace-crew-setting (project package key &optional default)
  "PROJECT's crew's setting KEY of PACKAGE (symbols), or DEFAULT.

PROJECT's crew's setting KEY of PACKAGE (symbols), kept in its crew.json
by package: with \"settings\": {\"telegram\": {\"threads\":
\"on-demand\"}}, (agent-workspace-crew-setting PROJECT \\='telegram
\\='threads \"per-agent\") is \"on-demand\"; DEFAULT if it doesn't say.
A string, a number or t as JSON has it; false and null nil, an array a
vector, an object a plist."
  (let ((settings (plist-get (agent-workspace--crew-settings project)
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
  "Remove PROJECT's crew's setting KEY of PACKAGE (symbols).
Its default again, written as `agent-workspace-crew-setting-set' writes
it; a package left without one gone from crew.json's settings."
  (agent-workspace--crew-setting-change project package key :remove))

(defun agent-workspace--crew-settings (project)
  "PROJECT's crew's settings of other packages, as crew.json has them.
\(:telegram (:threads \"on-demand\")): its crew.json's, read the first
time (only looked at)."
  (let* ((root (agent-workspace--root project))
         (settings (gethash root agent-workspace--crew-settings :unread)))
    (if (eq settings :unread)
        (puthash root (plist-get (car (agent-workspace-crew-read root t)) :settings)
                 agent-workspace--crew-settings)
      settings)))

(defun agent-workspace--crew-settings-load (project crew)
  "PROJECT's crew's settings as CREW (its crew.json, as read) has them.
Each that changed since they were last read told to
`agent-workspace-crew-setting-functions'."
  (let* ((root (agent-workspace--root project))
         (old (gethash root agent-workspace--crew-settings :unread)))
    (puthash root (plist-get crew :settings) agent-workspace--crew-settings)
    ;; Never read: nobody asked, nothing to tell.
    (unless (eq old :unread)
      (agent-workspace--crew-settings-tell root old (plist-get crew :settings)))))

(defun agent-workspace--crew-settings-tell (project old new)
  "Each of PROJECT's crew's settings that OLD and NEW differ in, told.
To `agent-workspace-crew-setting-functions'; OLD and NEW as crew.json
has them (function `agent-workspace--crew-settings')."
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
          (run-hook-with-args 'agent-workspace-crew-setting-functions project
                              (named (car pair)) (named (cdr pair))))))))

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
         (old (agent-workspace--crew-settings root)))
    (if (agent-workspace--crew-written-p root)
        (let ((new (agent-workspace--crew-settings-with old package key value)))
          (unless (equal new old)
            (puthash root new agent-workspace--crew-settings)
            (agent-workspace--crew-save-soon root)))
      (agent-workspace--crew-settings-write root package key value))
    (agent-workspace--crew-settings-tell root old (agent-workspace--crew-settings root))))

(defun agent-workspace--crew-settings-write (project package key value)
  "PROJECT's crew.json's settings with PACKAGE's KEY VALUE, written now.

PROJECT's crew.json's settings with PACKAGE's KEY VALUE (keywords; VALUE
as JSON has it, or :remove), written now, the rest of it as it was: its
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
    (let* ((settings (agent-workspace--crew-settings-read (plist-get data :settings) #'ignore))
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
      (puthash root new agent-workspace--crew-settings))))

(provide 'agent-workspace-saved)

;;; agent-workspace-saved.el ends here
