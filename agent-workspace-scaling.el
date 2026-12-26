;;; agent-workspace-scaling.el --- A crew scaled by its queues: its options  -*- lexical-binding: t; -*-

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

;; The options a crew is scaled by its queues with: how long its issues
;; wait before an agent is added, how long an agent is idle before it goes,
;; and how many there may be.  Only read here: scaling-decide.el
;; decides by them, scaling-act.el and scaling-remove.el change the crew.
;; max_test_suites is bin/agent-workspace suite's (request.el), scaling on
;; or off.
;;
;; WHERE THEY ARE
;; In crew.json's settings (saved.el), each optional:
;;
;;   "settings": {
;;     "scaling": {
;;       "enabled": true,
;;       "add_after_minutes": 10,
;;       "down_to_one_after_minutes": 15,
;;       "down_to_zero_after_minutes": 60,
;;       "max_per_role": 3,
;;       "max_agents": 8,
;;       "max_test_suites": 2,
;;       "exclude_roles": ["designer"],
;;       "roles": {"builder": {"max": 2, "add_after_minutes": 2},
;;                 "reviewer": {"min": 1, "down_to_one_after_minutes": 20}}
;;     }
;;   }
;;
;; "roles" has a role's own: max, in place of max_per_role; min, the fewest
;; agents it's left with, or added up to; the three waiting times, each in
;; place of the crew's.
;;
;; Four layers, key by key, the first that says a right value: yours
;; (.agent-shell/agent-workspace/crew.json), the project's committed one
;; (.agent-workspace/crew.json), your Emacs settings
;; (agent-workspace-scaling-...), their defaults.  "roles" is merged role by
;; role, each role's key by key.  "enabled", the switch, is crew.json's
;; alone: off, unless one of the two says so, yours first, its false too.
;;
;; Read as the rest of crew.json is: as the crew opens, and with gR.  Saving
;; the crew as the project's leaves the committed ones as they are.
;;
;; Their mistakes are warnings, each naming its file, as the crew opens and
;; with gR (each once, until it's mended): "crew.json: its settings' scaling:
;; max_agents \"8\" isn't a whole number above 0: ignored".  The next layer's
;; value applies.  A role's min above its max, as merged, is one of the file
;; the min is in.  A role the project hasn't got is a mistake in a file, not
;; in your Emacs settings: they're every project's.
;;
;; `agent-workspace-scaling-options' gives them all, merged.
;;
;; THE AGENTS IT ADDED
;; Marked (`agent-workspace-scaled-p'), in your crew.json too ("scaled":
;; true), so they're known after a restart; never in the project's committed
;; crew, unless you pin one (pins.el): they come and go with the queues.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-roles)
(require 'agent-workspace-saved)

;; ====== VARIABLES ======

(defconst agent-workspace--scaling-old-file ".agent-workspace/scaling.json"
  "Where a project's options were before crew.json had them: not read.
Only said, if a project still has it.")

(defcustom agent-workspace-scaling-add-after-minutes 10
  "Minutes a role's issues wait, ready, before one more agent is added."
  :type 'number
  :group 'agent-workspace)

(defcustom agent-workspace-scaling-down-to-one-after-minutes 15
  "Minutes an agent is idle before it goes, while its role has several.
Each counts its own, from when it became idle itself; those at work count
among the several.  The last one of a role waits for
`agent-workspace-scaling-down-to-zero-after-minutes'."
  :type 'number
  :group 'agent-workspace)

(defcustom agent-workspace-scaling-down-to-zero-after-minutes 60
  "Minutes the last agent of a role is idle before it goes too."
  :type 'number
  :group 'agent-workspace)

(defcustom agent-workspace-scaling-max-per-role 3
  "The most agents of one role scaling goes up to."
  :type 'natnum
  :group 'agent-workspace)

(defcustom agent-workspace-scaling-max-agents 8
  "The most agents in the whole crew scaling goes up to.
Everyone counts, the lead and pinned agents too."
  :type 'natnum
  :group 'agent-workspace)

(defcustom agent-workspace-scaling-max-test-suites 2
  "The most test suites a crew's agents run at once, scaling on or off.
Those of the scripts that ask for a place (bin/agent-workspace suite)."
  :type 'natnum
  :group 'agent-workspace)

(defcustom agent-workspace-scaling-exclude-roles nil
  "The roles that never scale, by name: (\"designer\")."
  :type '(repeat string)
  :group 'agent-workspace)

(defcustom agent-workspace-scaling-roles nil
  "What a single role has of its own: ((\"builder\" :max 3 :min 1)).

:max, the most agents of it, in place of
`agent-workspace-scaling-max-per-role'; :min, the fewest: scaling never
leaves it with fewer, and adds up to it with no issue waiting, within the
limits (default: 0).

:add-after-minutes, :down-to-one-after-minutes and
:down-to-zero-after-minutes, its waiting times, each in place of the
crew's (`agent-workspace-scaling-add-after-minutes'...)."
  :type '(alist :key-type (string :tag "Role")
                :value-type (plist :options ((:max natnum)
                                             (:min natnum)
                                             (:add-after-minutes number)
                                             (:down-to-one-after-minutes number)
                                             (:down-to-zero-after-minutes number))))
  :group 'agent-workspace)

(defconst agent-workspace--scaling-keys
  '((:add-after-minutes agent-workspace-scaling-add-after-minutes minutes)
    (:down-to-one-after-minutes agent-workspace-scaling-down-to-one-after-minutes minutes)
    (:down-to-zero-after-minutes agent-workspace-scaling-down-to-zero-after-minutes minutes)
    (:max-per-role agent-workspace-scaling-max-per-role count)
    (:max-agents agent-workspace-scaling-max-agents count)
    (:max-test-suites agent-workspace-scaling-max-test-suites count)
    (:exclude-roles agent-workspace-scaling-exclude-roles names)
    (:roles agent-workspace-scaling-roles limits))
  "The options: (KEY VARIABLE TYPE) each.
KEY as `agent-workspace-scaling-options' has it (crew.json's with _ for
-), VARIABLE its Emacs setting, TYPE what its value is
\(`agent-workspace--scaling-types').")

(defconst agent-workspace--scaling-role-keys
  '((:max count)
    (:min least)
    (:add-after-minutes minutes)
    (:down-to-one-after-minutes minutes)
    (:down-to-zero-after-minutes minutes))
  "What a role may have of its own, under :roles: (KEY TYPE) each.
As `agent-workspace--scaling-keys' has them.")

(defconst agent-workspace--scaling-types
  '((minutes . "a number of minutes, 0 or more")
    (count . "a whole number above 0")
    (least . "a whole number, 0 or more")
    (names . "a list of roles' names")
    (limits . "each role's own options, {\"reviewer\": {\"max\": 2}}"))
  "What each type of option is, as a problem says it.")

(defvar agent-workspace--scaling-said (make-hash-table :test #'equal)
  "A project's problems with its scaling options, as last said.
One is said again only once it was mended, or as its crew is read.")

(defvar agent-workspace--scaled (make-hash-table :test #'eq :weakness 'key)
  "The agents scaling added: an agent to t.")

;; ====== THE AGENTS IT ADDED ======

(defun agent-workspace-scaled-p (agent)
  "Non-nil if scaling added AGENT to its crew, not you."
  (gethash agent agent-workspace--scaled))

(defun agent-workspace--scaled-set (agent on)
  "AGENT one scaling added (ON non-nil), or not."
  (if on
      (puthash agent t agent-workspace--scaled)
    (remhash agent agent-workspace--scaled)))

;; ====== THE EMACS SETTINGS ======

(defun agent-workspace--scaling-right-p (type value)
  "Non-nil if VALUE, in Lisp, is of TYPE (`agent-workspace--scaling-types').
A count: 3; names: (\"designer\"); limits: ((\"reviewer\" :max 2 :min 1))."
  (pcase type
    ('minutes (and (numberp value) (>= value 0)))
    ('count (and (integerp value) (> value 0)))
    ('least (natnump value))
    ('names (and (proper-list-p value) (seq-every-p #'stringp value)))
    ('limits (and (proper-list-p value)
                  (seq-every-p (lambda (limit)
                                 (and (proper-list-p limit)
                                      (stringp (car limit))
                                      (cl-evenp (length (cdr limit)))
                                      (cl-loop for (key own) on (cdr limit) by #'cddr
                                               for type = (cadr (assq key agent-workspace--scaling-role-keys))
                                               always (and type (agent-workspace--scaling-right-p type own)))))
                               value)))))

(defun agent-workspace--scaling-settings (problem)
  "The options your Emacs settings give, a plist of every key.
PROBLEM, a function as `format' returning nil, said of a wrong one: its
default instead."
  (cl-loop for (key variable type) in agent-workspace--scaling-keys
           for value = (symbol-value variable)
           append (list key (if (agent-workspace--scaling-right-p type value)
                                value
                              (funcall problem "%s: %S isn't %s: its default instead" variable value
                                       (alist-get type agent-workspace--scaling-types))
                              (eval (car (get variable 'standard-value)) t)))))

;; ====== A CREW FILE'S ======

(defun agent-workspace--scaling-shown (value)
  "VALUE, JSON as it is (`agent-workspace--crew-json-as-is'), as JSON text."
  (agent-workspace--crew-json (agent-workspace--crew-json-printed value)))

(defun agent-workspace--scaling-key-name (key)
  "KEY, a keyword of a JSON object, as its file has it: \"max_agents\"."
  (substring (symbol-name key) 1))

(defun agent-workspace--scaling-key-find (name keys)
  "The entry of KEYS, (KEY ...) each, that NAME, a file's key, is of, or nil.
\"max_agents\" is :max-agents's."
  (seq-find (lambda (entry)
              (equal (string-replace "-" "_" (agent-workspace--scaling-key-name (car entry))) name))
            keys))

(defun agent-workspace--scaling-names-read (value roles problem)
  "VALUE, a file's exclude_roles, a vector of names, as a list.
Those of ROLES, a project's (an alist by name); another one said with
PROBLEM and left out."
  (seq-filter (lambda (name)
                (or (assoc name roles)
                    (ignore (funcall problem "exclude_roles %s: no such role (%s): ignored"
                                     (agent-workspace--scaling-shown name)
                                     (string-join (mapcar #'car roles) ", ")))))
              value))

(defun agent-workspace--scaling-limits-read (value roles problem)
  "VALUE, a file's roles, an object, as ((\"reviewer\" :max 2 :min 1)).
ROLES, a project's (an alist by name).  What's wrong said with PROBLEM and
left out, the others kept."
  (cl-loop
   for (key limit) on value by #'cddr
   for name = (agent-workspace--scaling-key-name key)
   append
   (cond
    ((not (assoc name roles))
     (funcall problem "roles %s: no such role (%s): ignored"
              (agent-workspace--scaling-shown name) (string-join (mapcar #'car roles) ", ")))
    ((not (agent-workspace--crew-json-object-p limit))
     (funcall problem "roles' %s %s isn't an object, {\"max\": 2}: ignored"
              name (agent-workspace--scaling-shown limit)))
    (t
     (when-let* ((own (cl-loop
                       for (json value) on limit by #'cddr
                       for text = (agent-workspace--scaling-key-name json)
                       for (key type) = (agent-workspace--scaling-key-find text agent-workspace--scaling-role-keys)
                       if (not key)
                       do (funcall problem "roles' %s: unknown key %s: ignored" name
                                   (agent-workspace--scaling-shown text))
                       else if (agent-workspace--scaling-right-p type value)
                       append (list key value)
                       else do (funcall problem "roles' %s's %s %s isn't %s: ignored" name text
                                        (agent-workspace--scaling-shown value)
                                        (alist-get type agent-workspace--scaling-types)))))
       (list (cons name own)))))))

(defun agent-workspace--scaling-switch (settings)
  "The switch in SETTINGS, a crew file's: t, :false, or nil if it doesn't say.
SETTINGS as function `agent-workspace--crew-settings' has them."
  (car (memq (plist-get (plist-get settings :scaling) :enabled) '(t :false))))

(defun agent-workspace--scaling-file-read (settings roles problem)
  "The options in SETTINGS, a crew file's: a plist of those it says right.
SETTINGS as function `agent-workspace--crew-settings' has them; :enabled
as `agent-workspace--scaling-switch' has it.  ROLES, its project's (an
alist by name).  PROBLEM, a function as `format' returning nil, said of
what's wrong."
  (cl-loop
   for (json value) on (plist-get settings :scaling) by #'cddr
   for name = (agent-workspace--scaling-key-name json)
   for (key _ type) = (agent-workspace--scaling-key-find name agent-workspace--scaling-keys)
   if (eq json :enabled)
   append (if-let* ((switch (agent-workspace--scaling-switch settings)))
              (list :enabled switch)
            (funcall problem "enabled %s isn't true or false: ignored" (agent-workspace--scaling-shown value)))
   else if (not key)
   do (funcall problem "unknown key %s: ignored" (agent-workspace--scaling-shown name))
   else if (pcase type
              ('names (and (vectorp value) (seq-every-p #'stringp value)))
              ('limits (agent-workspace--crew-json-object-p value))
              (_ (agent-workspace--scaling-right-p type value)))
   append (list key (pcase type
                      ('names (agent-workspace--scaling-names-read value roles problem))
                      ('limits (agent-workspace--scaling-limits-read value roles problem))
                      (_ value)))
   else do (funcall problem "%s %s isn't %s: ignored" name (agent-workspace--scaling-shown value)
                    (alist-get type agent-workspace--scaling-types))))

(defun agent-workspace--scaling-on-p (project)
  "Non-nil if PROJECT's crew.json turns scaling on.
Its settings as they're kept in Emacs: no file read, no mistake said."
  (eq t (or (agent-workspace--scaling-switch (agent-workspace--crew-settings project))
            (agent-workspace--scaling-switch (agent-workspace--crew-project-settings project)))))

(defun agent-workspace--scaling-most (project)
  "PROJECT's max_agents, as `agent-workspace-scaling-options' gives it.
From what's kept in Emacs, as `agent-workspace--scaling-on-p': for a
header line, drawn at each redisplay."
  (seq-find (lambda (value) (agent-workspace--scaling-right-p 'count value))
            (list (plist-get (plist-get (agent-workspace--crew-settings project) :scaling) :max_agents)
                  (plist-get (plist-get (agent-workspace--crew-project-settings project) :scaling) :max_agents)
                  agent-workspace-scaling-max-agents
                  (eval (car (get 'agent-workspace-scaling-max-agents 'standard-value)) t))))

;; ====== ALL OF THEM ======

(defun agent-workspace--scaling-merge (key layers)
  "KEY's value in LAYERS, plists, the first that has it winning."
  (plist-get (seq-find (lambda (layer) (plist-member layer key)) layers) key))

(defun agent-workspace--scaling-roles-merge (layers problems)
  "The :roles of LAYERS, plists of options, merged role by role, key by key.
\((:roles ((\"reviewer\" :max 2))) (:roles ((\"reviewer\" :max 4 :min 1)
\(\"builder\" :max 6)))) gives reviewer :max 2 :min 1, builder :max 6.

A :min above the role's :max, so merged, is said with its layer's function
in PROBLEMS, as `format' each, and the next layer's :min holds."
  (cl-loop
   for role in (seq-uniq (seq-mapcat (lambda (layer) (mapcar #'car (plist-get layer :roles))) layers))
   for owns = (mapcar (lambda (layer) (cdr (assoc role (plist-get layer :roles)))) layers)
   for max = (agent-workspace--scaling-merge :max owns)
   for fitting = (cl-loop for own in owns
                          for problem in problems
                          for min = (plist-get own :min)
                          if (not (and min max (> min max))) collect own
                          else do (funcall problem "roles' %s's min %d is above its max, %d: ignored" role min max)
                          ;; One under it isn't used: not looked at.
                          until (and min (or (not max) (<= min max))))
   collect (cons role
                 (cl-loop for (key) in agent-workspace--scaling-role-keys
                          for from = (if (eq key :min) fitting owns)
                          when (seq-some (lambda (own) (plist-member own key)) from)
                          append (list key (agent-workspace--scaling-merge key from))))))

(defun agent-workspace--scaling-read (project)
  "PROJECT's options for scaling and what's wrong: (OPTIONS . PROBLEMS).
OPTIONS as `agent-workspace-scaling-options' gives them; PROBLEMS, each
\"FILE: what\" (an Emacs setting's, \"VARIABLE: what\")."
  (let ((problems nil))
    (cl-flet* ((say (format &rest args)
                 (push (apply #'format format args) problems)
                 nil)
               (say-in (where)
                 (lambda (format &rest args) (say "%s: %s" where (apply #'format format args))))
               (read (settings problem)
                 (when (plist-get settings :scaling)
                   (agent-workspace--scaling-file-read settings (agent-workspace-roles project) problem))))
      ;; Each layer read, whichever says: each one's mistakes are said.
      (let* ((mine (say-in (concat (agent-workspace--crew-file-name) ": its settings' scaling")))
             (ours (say-in (concat agent-workspace-project-crew-file ": its settings' scaling")))
             (layers (list (read (agent-workspace--crew-settings project) mine)
                           (read (agent-workspace--crew-project-settings project) ours)
                           (agent-workspace--scaling-settings #'say))))
        (when (file-exists-p (expand-file-name agent-workspace--scaling-old-file project))
          (say "%s isn't read any more: move its options to %s, in its settings' scaling, then delete it"
               agent-workspace--scaling-old-file agent-workspace-project-crew-file))
        (cons (append (list :enabled (eq (agent-workspace--scaling-merge :enabled layers) t))
                      (cl-loop for (key) in agent-workspace--scaling-keys
                               append (list key (if (eq key :roles)
                                                    (agent-workspace--scaling-roles-merge
                                                     layers (list mine ours (say-in 'agent-workspace-scaling-roles)))
                                                  (agent-workspace--scaling-merge key layers)))))
              (nreverse problems))))))

(defun agent-workspace-scaling-options (&optional project)
  "PROJECT's options for scaling its crew (default: the current project's).

A plist: :enabled, non-nil if scaling is on, then each option, your
crew.json's over the project's committed one, over your Emacs settings:

  (:enabled t :add-after-minutes 10 :down-to-one-after-minutes 15
   :down-to-zero-after-minutes 60 :max-per-role 3 :max-agents 8
   :max-test-suites 2 :exclude-roles (\"designer\")
   :roles ((\"reviewer\" :max 2 :min 1 :add-after-minutes 5)))

An edit of a file holds once it's read again, as the crew opens or with
gR.  What's wrong is shown as warnings, each once until it's mended."
  (let ((root (agent-workspace--root (or project (agent-workspace-project)
                                         (user-error "No project here: a git repository has one")))))
    (pcase-let ((`(,options . ,problems) (agent-workspace--scaling-read root)))
      (dolist (problem problems)
        (unless (member problem (gethash root agent-workspace--scaling-said))
          (display-warning 'agent-workspace problem)))
      (puthash root problems agent-workspace--scaling-said)
      options)))

(defun agent-workspace--scaling-check (project)
  "Say what's wrong with PROJECT's options for scaling, all of it again.
As its crew.json is read: its crew opened, gR."
  (remhash (agent-workspace--root project) agent-workspace--scaling-said)
  (agent-workspace-scaling-options project))

(provide 'agent-workspace-scaling)

;;; agent-workspace-scaling.el ends here
