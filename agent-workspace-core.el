;;; agent-workspace-core.el --- The model: a project's crew of agents  -*- lexical-binding: t; -*-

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

;; The agent workspace's model: a project's crew of agents, each with a name, a
;; role, a colour and a state, and what you do to one.
;;
;; An agent is a record (`agent-workspace-agent'), kept in its project's crew
;; while Emacs runs.  Its session is agent-shell's (session.el), in its own
;; worktree (worktree.el); its state follows the session's events, never
;; polled.  The other parts (the app, the room) read the records and listen to
;; `agent-workspace-change-functions'.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--worktree-tidy "agent-workspace-worktree")
(declare-function agent-workspace--borrow-noted "agent-workspace-worktree-borrow")
(defvar agent-workspace--borrows)
(declare-function agent-workspace--branch-say "agent-workspace-worktree")
(declare-function agent-workspace--worktrees-go "agent-workspace-worktree")
;; Steps (iter-defun), no defun to find.
(declare-function agent-workspace--worktree-leave-steps "agent-workspace-worktree" t t)
(declare-function agent-workspace--worktree-live "agent-workspace-worktree")
(declare-function agent-workspace--project-role "agent-workspace-roles")
(declare-function agent-workspace--role-deny "agent-workspace-session")
(declare-function agent-workspace--model-p "agent-workspace-roles")
(declare-function agent-shell-config-option "agent-shell")

;; worktree.el and session.el, loaded after.
(declare-function agent-workspace-worktree-ensure "agent-workspace-worktree")
(declare-function agent-workspace--worktree-make "agent-workspace-worktree")
(declare-function agent-workspace-worktree-directory "agent-workspace-worktree")
(declare-function agent-workspace-worktree-move "agent-workspace-worktree")
(declare-function agent-workspace-worktree-move-blocker "agent-workspace-worktree")
(declare-function agent-workspace--name-left-p "agent-workspace-new")
(declare-function agent-workspace-crew-members "agent-workspace-saved")
(declare-function agent-workspace-crew-saved "agent-workspace-saved")
(declare-function agent-workspace--bd-give-back "agent-workspace-issues")
(declare-function agent-workspace--issue-left "agent-workspace-worktree-repositories")
(declare-function agent-workspace--bd-claim "agent-workspace-issues")
(declare-function agent-workspace-coordinator-claim-for "agent-workspace-coordinator")
(declare-function agent-workspace--issue-know "agent-workspace-flow-prompt")
(declare-function agent-workspace-worktree-fate "agent-workspace-worktree")
(declare-function agent-workspace-worktree-remove "agent-workspace-worktree")
(declare-function agent-workspace-worktree-work "agent-workspace-worktree")
(declare-function agent-workspace-issue-branch-open "agent-workspace-worktree")
(declare-function agent-workspace--issue-branch-then "agent-workspace-worktree")
(declare-function agent-workspace--issue-branch-undo "agent-workspace-worktree")
(declare-function agent-workspace--opening-p "agent-workspace-worktree")
(declare-function agent-workspace--opening-wait "agent-workspace-worktree")
(declare-function agent-workspace--turn-branch "agent-workspace-worktree")
(declare-function agent-workspace--branch-sync "agent-workspace-worktree")
(declare-function agent-workspace--start "agent-workspace-session")
(declare-function agent-workspace--stands-out-p "agent-workspace-app-look")
(declare-function agent-workspace--readable-face "agent-workspace-app-look")
(declare-function agent-workspace--start-asked-p "agent-workspace-session")
(declare-function agent-workspace--once-started-run "agent-workspace-session")
(declare-function agent-workspace--start-tries-forget "agent-workspace-start")
(declare-function agent-workspace--stop "agent-workspace-session")
(declare-function agent-workspace--process-table "agent-workspace-session")
(declare-function agent-workspace-send "agent-workspace-session")
(declare-function agent-shell--emit-event "agent-shell")
(declare-function agent-ui-waiting "agent-ui-agent")
(defvar agent-workspace-kind)
(defvar agent-shell--state)
(declare-function agent-workspace--check-role "agent-workspace-roles")
(declare-function agent-workspace--check-room "agent-workspace-roles")
(declare-function agent-workspace--worker-role-noted "agent-workspace-workers")
(declare-function agent-shell-interrupt "agent-shell")
(declare-function agent-workspace--background-words "agent-workspace-background")
(declare-function agent-workspace--background-heard "agent-workspace-background")
(declare-function agent-workspace--background-turn-end "agent-workspace-background")
(declare-function agent-workspace--background-seen "agent-workspace-background")
(declare-function agent-workspace--background-prompted "agent-workspace-background")
(declare-function agent-workspace--once-recover "agent-workspace-once")
(declare-function agent-workspace--once-kept "agent-workspace-once")
(declare-function agent-workspace--once-register "agent-workspace-once")
(declare-function agent-workspace--once-turn-over "agent-workspace-once")
(declare-function agent-workspace--unfinished-turn-over "agent-workspace-coordinator-unfinished")
(declare-function agent-workspace--place-ended "agent-workspace-place")
(declare-function agent-workspace--once-work-text "agent-workspace-once")

;; ====== VARIABLES ======

(defcustom agent-workspace-colours
  '("blue" "magenta" "green" "yellow" "cyan" "red" "white" "black"
    "orange" "violet" "teal" "pink" "emerald" "lime" "rose" "sky" "lavender" "mint" "peach" "olive"
    "brown")
  "The colours agents get, in the order a free one is taken.

The colours agents get, in the order a free one is taken, one for each
of `agent-workspace-names': a face's foreground each
\(`agent-workspace-colour-face').  First the theme's ANSI faces
\(`ansi-color-blue'...), red the last of their hues (on a bar it reads
as an error); then the agent workspace's own
\(`agent-workspace-colour-orange'...)."
  :type '(repeat string)
  :group 'agent-workspace)

;; Past the theme's 8 ANSI colours, 13 of our own, and the coordinator's grey,
;; no agent's.  As fixed here each is told apart from doom-one's and
;; doom-one-light's 8 and from the others, side by side, readable on their
;; background, and a colour of its own in a 256-colour terminal.  None of them
;; is a red: on a bar red reads as an error.  With more colours, its shade is
;; worked out from these for the theme in use (agent-workspace-shades.el).
(defconst agent-workspace--fixed-colours
  '(("coordinator" "#666b75" "#a3a8b3")
    ("orange" "#c25602" "#fe933b")
    ("violet" "#4a4aa3" "#8d8dff")
    ("teal" "#157e7d" "#56b9b6")
    ("pink" "#d04a9c" "#ffaed4")
    ("emerald" "#0c743b" "#48ab67")
    ("lime" "#76820f" "#e1ec6f")
    ("rose" "#a33a55" "#e57eae")
    ("sky" "#015a80" "#aae9ff")
    ("lavender" "#856dbc" "#e6d1ff")
    ("mint" "#055b48" "#90e9c0")
    ("peach" "#ad745d" "#fdddc9")
    ("olive" "#525008" "#999740")
    ("brown" "#774c33" "#bca191"))
  "The colours of our own as fixed: (NAME LIGHT DARK)...
LIGHT: on a light background; DARK: on a dark one.")

(defun agent-workspace--fixed-spec (name)
  "The face spec of the colour of our own NAME, as fixed."
  (pcase-let ((`(,light ,dark) (cdr (assoc name agent-workspace--fixed-colours))))
    `((((background light)) :foreground ,light) (t :foreground ,dark))))

;; The coordinator's, no agent's: a grey, told apart from theirs by having no
;; hue, and lighter than shadow, which an agent not there to work is drawn in.
(defface agent-workspace-coordinator
  (agent-workspace--fixed-spec "coordinator")
  "The coordinator's colour.
On its lane in the minimap, and its avatar and name in the Activity panel."
  :group 'agent-workspace)

(defface agent-workspace-colour-orange
  (agent-workspace--fixed-spec "orange")
  "An agent's colour, orange (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defface agent-workspace-colour-violet
  (agent-workspace--fixed-spec "violet")
  "An agent's colour, violet (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defface agent-workspace-colour-teal
  (agent-workspace--fixed-spec "teal")
  "An agent's colour, teal (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defface agent-workspace-colour-pink
  (agent-workspace--fixed-spec "pink")
  "An agent's colour, pink (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defface agent-workspace-colour-emerald
  (agent-workspace--fixed-spec "emerald")
  "An agent's colour, emerald (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defface agent-workspace-colour-lime
  (agent-workspace--fixed-spec "lime")
  "An agent's colour, lime (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defface agent-workspace-colour-rose
  (agent-workspace--fixed-spec "rose")
  "An agent's colour, rose (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defface agent-workspace-colour-sky
  (agent-workspace--fixed-spec "sky")
  "An agent's colour, sky (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defface agent-workspace-colour-lavender
  (agent-workspace--fixed-spec "lavender")
  "An agent's colour, lavender (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defface agent-workspace-colour-mint
  (agent-workspace--fixed-spec "mint")
  "An agent's colour, mint (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defface agent-workspace-colour-peach
  (agent-workspace--fixed-spec "peach")
  "An agent's colour, peach (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defface agent-workspace-colour-olive
  (agent-workspace--fixed-spec "olive")
  "An agent's colour, olive (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defface agent-workspace-colour-brown
  (agent-workspace--fixed-spec "brown")
  "An agent's colour, brown (see `agent-workspace-colours')."
  :group 'agent-workspace)

(defvar agent-workspace-change-functions nil
  "Called with an agent and what changed, a symbol:
`created', `state', `renamed', `colour', `role', `settings' (its model,
mode or effort), `mode' (its session's changed, for that session), `issue',
`branch' (the one its worktree is on), `held' (at
rest, held behind the main branch, or no longer), `panels' (one opened
or closed), `canvas' (one of its Agent UI canvases closed or emptied),
`loop' (turned on or off), `session' (a new one started), `favourite'
\(marked or unmarked), `pinned' (or unpinned), `hold' (held or
released, or its minute to look begun or over), `moved' (its worktree, to
its folder, as its session starts), `unmoved' (a move failed),
`forgotten', `closed' (its crew closed).")

(defvar agent-workspace-closing-functions nil
  "Called with a project as its crew closes, before any agent stops.")

(defvar agent-workspace-moving-functions nil
  "Called with an agent whose worktree is about to move (it's renamed).

Called with an agent whose worktree is about to move (it's renamed, or its
session starts and its folder is named as before, ROLE-NAME), its session
stopped: what's open there closed, to open again in the new one once it's
`renamed' or `moved', or where it was if it's `unmoved' (the move failed).")

(defvar agent-workspace-state-change-functions nil
  "Called with an agent, its old state and its new one.

Called with an agent, its old state and its new one, when its state
changes (before `agent-workspace-change-functions').")

(defvar agent-workspace-renamed-functions nil
  "Called with an agent just renamed and its name before:
what's kept by its name (its queued events, its threads) follows it.")

(defvar agent-workspace-hand-functions nil
  "Called with an agent that raised its hand, its ask set:
for each request, a second one while the first still waits too.")

;; ITS PARTS' OWN HANDLERS
;; Its hooks are yours: its parts' own functions aren't added to them as
;; they load, but called first where each runs, in the order they ran in
;; when they were added (`agent-workspace--run-hook').

(defun agent-workspace--run-hook (handlers hook &rest args)
  "Call HANDLERS (its parts' own: function symbols) with ARGS, then HOOK's."
  (dolist (handler handlers)
    (apply handler args))
  (apply #'run-hook-with-args hook args))

(defun agent-workspace--run-hook-until-success (handlers hook &rest args)
  "Call HANDLERS with ARGS, then HOOK's, until one returns non-nil: its value."
  (or (seq-some (lambda (handler) (apply handler args)) handlers)
      (apply #'run-hook-with-args-until-success hook args)))

(defconst agent-workspace--change-handlers
  ;; Scaling's first: an agent it makes is marked before the app draws it.
  '(agent-workspace--scaling-look-h agent-workspace--hold-changed-h
    agent-workspace--panels-changed-h agent-workspace--names-changed-h
    agent-workspace--headers-stale agent-workspace--crew-panels-h
    agent-workspace--favourites-changed-h
    agent-workspace--crew-changed-h agent-workspace--dispatch-changed-h
    agent-workspace--sidebar-changed-h
    agent-workspace--minimap-changed-h agent-workspace--activity-branch-h
    agent-workspace--panels-moved-h agent-workspace--branches-changed-h
    agent-workspace--room-changed-h agent-workspace--issues-changed-h
    agent-workspace--reader-changed-h agent-workspace--log-changed-h
    agent-workspace--changed-h agent-workspace--dispatch-created-h
    agent-workspace--repositories-changed-h agent-workspace--monitors-changed-h
    agent-workspace--once-changed-h agent-workspace--queue-changed-h
    agent-workspace--removal-changed-h agent-workspace--scaling-kept-changed-h
    agent-workspace--pause-changed-h
    agent-workspace--questions-changed-h agent-workspace--unfinished-changed-h
    agent-workspace--steps-changed-h)
  "Its parts' own handlers:
called first where `agent-workspace-change-functions' runs.")

(defconst agent-workspace--closing-handlers
  ;; A removal called off has the coordinator look again: before its look
  ;; is stopped.
  '(agent-workspace--removal-closing-h
    agent-workspace--crew-closing-h agent-workspace--monitors-closing-h
    agent-workspace--log-closing-h agent-workspace--dispatch-closing-h
    agent-workspace--sidebar-closing-h agent-workspace--minimap-cancel
    agent-workspace--scaling-closing-h agent-workspace--pause-closing-h
    agent-workspace--steps-closing-h)
  "Its parts' own handlers:
called first where `agent-workspace-closing-functions' runs.")

(defconst agent-workspace--moving-handlers
  '(agent-workspace--panels-moving-h)
  "Its parts' own handlers:
called first where `agent-workspace-moving-functions' runs.")

(defconst agent-workspace--state-change-handlers
  '(agent-workspace--background-state-h agent-workspace--activity-state-h
    agent-workspace--crew-state-h agent-workspace--dispatch-state-h
    agent-workspace--panels-state-h agent-workspace--offer-state-h
    agent-workspace--branches-turn-end-h agent-workspace--inbox-state-h
    agent-workspace--room-state-h agent-workspace--log-state-h
    agent-workspace--stalls-state-h agent-workspace--flow-parts-state-h
    agent-workspace--pulse-state-h
    agent-workspace--repositories-state-h agent-workspace--monitors-state-h
    agent-workspace--once-state-h agent-workspace--pause-state-h
    agent-workspace--unfinished-state-h agent-workspace--steps-state-h
    agent-workspace--start-state-h)
  "Its parts' own handlers:
called first where `agent-workspace-state-change-functions' runs.")

(defconst agent-workspace--renamed-handlers
  '(agent-workspace--messages-renamed-h agent-workspace--inbox-renamed-h
    agent-workspace--bd-renamed-h agent-workspace--log-renamed-h
    agent-workspace--favourites-renamed-h agent-workspace--crew-renamed-h
    agent-workspace--pause-renamed-h agent-workspace--questions-renamed-h)
  "Its parts' own handlers:
called first where `agent-workspace-renamed-functions' runs.")

(defconst agent-workspace--hand-handlers
  '(agent-workspace--room-hand-h)
  "Its parts' own handlers:
called first where `agent-workspace-hand-functions' runs.")

(defconst agent-workspace--open-handlers
  '(agent-workspace--crew-start)
  "Its parts' own handlers:
called first where `agent-workspace-open-functions' runs.")

(defconst agent-workspace--layout-handlers
  '(agent-workspace--crew-layout-h agent-workspace--compose-prompt-draw)
  "Its parts' own handlers:
called first where `agent-workspace-layout-functions' runs.")

(defconst agent-workspace--offer-skip-handlers
  '(agent-workspace-agent-loop agent-workspace-once-p agent-workspace-on-hold-p)
  "Its parts' own handlers:
called first where `agent-workspace-offer-skip-functions' runs.")

(defconst agent-workspace--issues-fetched-handlers
  '(agent-workspace--issues-mine-h agent-workspace--repositories-fetched-h
    agent-workspace--offer-fetched-h agent-workspace--room-issues-h
    agent-workspace--reader-fetched-h agent-workspace--pulse-fetched-h
    agent-workspace--flow-pane-fetched-h agent-workspace--scaling-fetched-h
    agent-workspace--questions-fetched-h agent-workspace--left-fetched-h
    agent-workspace--coordinator-fetched-h)
  "Its parts' own handlers:
called first where `agent-workspace-issues-fetched-functions' runs.")

(defconst agent-workspace--crew-setting-handlers
  '(agent-workspace--scaling-setting-h agent-workspace--steps-setting-h)
  "Its parts' own handlers:
called first where `agent-workspace-crew-setting-functions' runs.")

(defconst agent-workspace--monitor-handlers
  '(agent-workspace--monitors-pane-h)
  "Its parts' own handlers:
called first where `agent-workspace-monitor-functions' runs.")

(defconst agent-workspace--event-given-handlers
  '(agent-workspace--message-given-h)
  "Its parts' own handlers:
called first where `agent-workspace-event-given-functions' runs.")

(defconst agent-workspace--event-text-handlers
  '(agent-workspace--message-text agent-workspace--once-event-text)
  "Its parts' own handlers:
called first where `agent-workspace-event-text-functions' runs.")

(defconst agent-workspace--room-event-line-handlers
  '(agent-workspace--room-message-line)
  "Its parts' own handlers:
called first where `agent-workspace-room-event-line-functions' runs.")

(defconst agent-workspace--session-handlers
  '(agent-workspace--activity-watch agent-workspace--message-watch
    agent-workspace--room-watch agent-workspace--issues-watch
    agent-workspace--usage-watch agent-workspace--log-watch)
  "Its parts' own handlers:
called first where `agent-workspace-session-functions' runs.")

(defconst agent-workspace--context-handlers
  '(agent-workspace--roles-context agent-workspace--skill-context
    agent-workspace--handover-context agent-workspace--flow-context
    agent-workspace--message-context agent-workspace--once-spawns-context
    agent-workspace--once-context agent-workspace--borrow-context)
  "Its parts' own handlers:
called first where `agent-workspace-context-functions' runs.")

(defvar agent-workspace--hand-count 0 "Hands raised in this Emacs.")

(defvar agent-workspace-role-function #'agent-workspace--project-role
  "Called with a project and a role's name: the role, a plist.  Its keys:
:name, :description, :instructions (added to the agent's system prompt),
:model, :mode (Claude Code's permission mode), :effort, :tools (allowed),
:deny (disallowed), :mcp-servers.  Roles set it.")

(defvar agent-workspace--crews (make-hash-table :test #'equal)
  "The crews:
a project's root (the main checkout's) to its agents, in the order they
were made.")

;; ====== ONE EMACS A CREW ======
;; A project's crew runs in one Emacs: .agent-shell/agent-workspace/crew.lock
;; names it (its pid) while it does. Another Emacs opening the project (its
;; app, an agent made) is refused, saying where it runs; a lock whose Emacs
;; is gone is taken over. An Emacs is known by its process's name: "macs",
;; as neomacs is one too.

(defun agent-workspace--crew-lock-file (project)
  "PROJECT's crew lock."
  (expand-file-name ".agent-shell/agent-workspace/crew.lock" project))

(defun agent-workspace--crew-lock-holder (project)
  "The pid of another Emacs running PROJECT's crew.

The pid of another Emacs running PROJECT's crew (its lock's, alive, an
Emacs), or nil: none, this one, or a lock left by an Emacs gone."
  (when-let* ((file (agent-workspace--crew-lock-file project))
              ((file-readable-p file))
              (pid (condition-case nil
                       (with-temp-buffer (insert-file-contents file)
                                         (string-to-number (car (split-string (buffer-string)))))
                     (error nil)))
              ((and (> pid 0) (/= pid (emacs-pid))))
              (attributes (process-attributes pid)))
    (and (not (member (alist-get 'state attributes) '("Z" "X")))
         (string-search "macs" (downcase (or (alist-get 'comm attributes) "")))
         pid)))

(defun agent-workspace--crew-lock-check (project)
  "A user error if PROJECT's crew runs in another Emacs, saying where."
  (when-let* ((pid (agent-workspace--crew-lock-holder project)))
    (user-error "The crew of %s runs in another Emacs (pid %d): open it there"
                (file-name-nondirectory (directory-file-name project)) pid)))

(defun agent-workspace--crew-lock-take (project)
  "PROJECT's crew noted as running in this Emacs.

PROJECT's crew noted as running in this Emacs (after
`agent-workspace--crew-lock-check')."
  (let ((file (agent-workspace--crew-lock-file project)))
    (condition-case nil
        (progn
          (make-directory (file-name-directory file) t)
          (write-region (format "%d %s\n" (emacs-pid) (system-name)) nil file nil 'silent))
      (error nil))))

(defun agent-workspace--crew-lock-release (project)
  "PROJECT's crew no longer running in this Emacs:
its lock gone, if it's this Emacs's."
  (let ((file (agent-workspace--crew-lock-file project)))
    (when (and (file-readable-p file)
               (eql (condition-case nil
                        (with-temp-buffer (insert-file-contents file)
                                          (string-to-number (car (split-string (buffer-string)))))
                      (error nil))
                    (emacs-pid)))
      (condition-case nil (delete-file file) (error nil)))))

;; ====== AN AGENT ======

(cl-defstruct (agent-workspace-agent
               (:constructor agent-workspace--make-agent)
               (:copier nil))
  "An agent of a crew."
  name                       ; "ada": short, typed after # in the room
  role                       ; its role's name: "builder"; a worker's, its issue's, or nil
  colour                     ; one of `agent-workspace-colours': "blue"
  (kind 'claude-code)        ; which agent: a key of `agent-workspace-kinds'
  kind-given                 ; its kind given (made with one, crew.json's): kept, else its role's
  model                      ; its model, when not its role's
  mode                       ; its permission mode, when not its role's
  effort                     ; its reasoning effort, when not its role's
  project                    ; its crew's project: the main checkout's root
  worktree                   ; its worktree's folder (worktree.el)
  branch                     ; the branch its worktree is on: "agent/ada" at rest
  buffer                     ; its agent-shell session's buffer, while it runs
  (state 'asleep)            ; see THE STATES below
  since                      ; when its turn started (`float-time'), working
  ask                        ; its raised hand: (:kind permission :title ...)
  error                      ; why it's stuck: the error's message; or why it went home by itself, if known
  issue                      ; the issue you gave it: "proj-a1b"
  issue-title                ; that issue's title
  loop                       ; non-nil: its loop is on: given the next ready issue (coordinator-dispatch.el)
  stopping)                  ; non-nil while its session is stopped on purpose

(defun agent-workspace-colour-face (colour)
  "COLOUR's face, COLOUR one of `agent-workspace-colours' (use its foreground).

COLOUR's face, COLOUR one of `agent-workspace-colours' (use its
foreground): the agent workspace's own (\"orange\":
`agent-workspace-colour-orange'), else the theme's ANSI face (\"blue\":
`ansi-color-blue')."
  ;; Its faces, loaded when first used.  Not a `require' for each colour drawn:
  ;; it walks `current-load-list', long in an Emacs up for days, each time.
  (unless (featurep 'ansi-color)
    (require 'ansi-color))
  (let ((own (intern-soft (concat "agent-workspace-colour-" colour))))
    (if (facep own) own (intern (concat "ansi-color-" colour)))))

(defun agent-workspace--seen-colour-face (colour)
  "COLOUR's face as it's drawn, an agent's or a role's (use its foreground).
`agent-workspace-colour-face', or for one too close to the theme's
background to be seen (\"black\", in many dark themes), a face in the
nearest colour that can be read there."
  (let ((face (agent-workspace-colour-face colour)))
    (if (agent-workspace--stands-out-p face) face (agent-workspace--readable-face face))))

(defun agent-workspace-agent-face (agent)
  "AGENT's colour as a face (use its foreground).
See `agent-workspace-colour-face'.  One too close to the theme's
background to be seen (black, in many dark themes): a face in the nearest
colour that can be read there.  The agent's colour stays as it is."
  (agent-workspace--seen-colour-face (or (agent-workspace-agent-colour agent) "blue")))

;; A WORKER
;; An agent with no role of its own: it takes the role of each issue it's
;; given, and has none with no issue (workers.el). Kept beside its record, in
;; weak tables: gone with it.

(defvar agent-workspace--workers (make-hash-table :test #'eq :weakness 'key)
  "The agents that are workers: AGENT to t.")

(defvar agent-workspace--worker-taking (make-hash-table :test #'eq :weakness 'key)
  "The role each worker takes with the issue being given it: (ISSUE . ROLE).
Its own role is still the one before, or none, until that issue is its.")

(defvar agent-workspace--session-roles (make-hash-table :test #'eq :weakness 'key)
  "What each worker's session started with: (ROLE . ISSUE), each maybe nil.
Its rules are that role's until it ends, whatever role the worker has by then.")

(defun agent-workspace-worker-p (agent)
  "Non-nil if AGENT is a worker: it takes the role of each issue it's given."
  (gethash agent agent-workspace--workers))

(defun agent-workspace--worker-set (agent on)
  "AGENT a worker, if ON is non-nil."
  (if on (puthash agent t agent-workspace--workers) (remhash agent agent-workspace--workers)))

(defun agent-workspace-role-text (agent)
  "AGENT's role in words: its name, or \"worker\" for a worker with no issue."
  (or (agent-workspace-agent-role agent) "worker"))

(defun agent-workspace--session-started (agent)
  "What AGENT's session, there now, started with, if it's a worker, or nil.
\(ROLE . ISSUE), as `agent-workspace--session-roles' has it."
  (and (agent-workspace-worker-p agent)
       (buffer-live-p (agent-workspace-agent-buffer agent))
       (gethash agent agent-workspace--session-roles)))

(defun agent-workspace-session-role (agent)
  "The role AGENT's session works in: the one it started with, or nil.
A worker's own may be gone, or its next issue's, before that session ends:
its turn that handed the issue on goes on.  With no session, its own."
  (if-let* ((started (agent-workspace--session-started agent)))
      (car started)
    (agent-workspace-agent-role agent)))

(defun agent-workspace--session-role-text (agent)
  "The role AGENT's session works in, in words.
As `agent-workspace-role-text', of `agent-workspace-session-role'."
  (or (agent-workspace-session-role agent) "worker"))

(defun agent-workspace--role-name-on (agent &optional issue)
  "The name of the role AGENT works on ISSUE in, or nil.
A worker's: the one it takes with ISSUE, being given it; its own, if it has
ISSUE; else its session's, as with no ISSUE."
  (let ((taking (gethash agent agent-workspace--worker-taking)))
    (cond ((not (agent-workspace-worker-p agent)) (agent-workspace-agent-role agent))
          ((and issue (equal (car taking) issue)) (cdr taking))
          ((and issue (equal (agent-workspace-agent-issue agent) issue)) (agent-workspace-agent-role agent))
          (t (agent-workspace-session-role agent)))))

(defun agent-workspace--role-on (agent &optional issue)
  "The role AGENT works on ISSUE in, a plist.
See `agent-workspace--role-name-on'."
  (funcall agent-workspace-role-function
           (agent-workspace-agent-project agent)
           (agent-workspace--role-name-on agent issue)))

(defun agent-workspace-buffer-name (agent)
  "The name of AGENT's session buffer: \"ada · builder\"."
  (format "%s · %s" (agent-workspace-agent-name agent) (agent-workspace-role-text agent)))

(defvar agent-workspace-kinds)
(defvar agent-workspace-models)
(defvar agent-workspace-permission-mode)
(defconst agent-workspace-modes '("default" "acceptEdits" "plan" "auto" "dontAsk" "bypassPermissions")
  "Claude Code's permission modes (auto: Claude decides what needs your OK).")

(defun agent-workspace-kind-claude-code-p (kind)
  "Non-nil if KIND (of `agent-workspace-kinds') is Claude Code."
  (plist-get (alist-get kind agent-workspace-kinds) :claude-code))

(defconst agent-workspace--claude-code-kind
  '(:command-regexp "shell-snapshots/snapshot-"
    :subagent-meta (claudeCode parentToolUseId)
    :turn-end-meta _claude/origin
    :rules agent-workspace--claude-code-rules)
  "What a kind that's Claude Code has, unless its entry says otherwise.
A kind of `agent-workspace-kinds' with :claude-code: its Bash tool's
shells source its shell snapshot, claude-agent-acp names a sub-agent's
tool calls and a turn's model result, and its role's tools and deny go
to Claude Code's options.")

(defun agent-workspace--kind-get (kind key)
  "KIND's KEY in `agent-workspace-kinds'.
Its own, else Claude Code's for a kind that is (:claude-code: see
`agent-workspace--claude-code-kind'), else nil.  claude-code's
:turn-end-meta is _claude/origin; a kind saying :turn-end-meta nil has
none."
  (let ((plist (alist-get kind agent-workspace-kinds)))
    (if (plist-member plist key)
        (plist-get plist key)
      (and (plist-get plist :claude-code) (plist-get agent-workspace--claude-code-kind key)))))

(defun agent-workspace--meta-get (meta path)
  "The value at PATH, a list of keys, in META (an update's _meta, an alist).
\((claudeCode . ((parentToolUseId . \"toolu_1\")))) at (claudeCode
parentToolUseId) is \"toolu_1\"; nil if PATH is nil or isn't there."
  (and path (seq-reduce (lambda (alist key) (and (listp alist) (alist-get key alist))) path meta)))

(defun agent-workspace-kind-models (kind)
  "The models KIND's agents are offered (and a role's checked against):
Claude Code's, `agent-workspace-models'; another's, its :models (none:
none offered, none checked)."
  (if (agent-workspace-kind-claude-code-p kind)
      agent-workspace-models
    (plist-get (alist-get kind agent-workspace-kinds) :models)))

(defun agent-workspace-kind-modes (kind)
  "KIND's permission modes, their ids: Claude Code's, `agent-workspace-modes';
another's, its :modes (none: not known, none checked)."
  (if (agent-workspace-kind-claude-code-p kind)
      agent-workspace-modes
    (plist-get (alist-get kind agent-workspace-kinds) :modes)))

(defun agent-workspace-kind-mode (kind)
  "The mode KIND's agents start in when neither they nor their role chose one:
Claude Code's, `agent-workspace-permission-mode' (auto); another's, its
:mode (none: its own default)."
  (if (agent-workspace-kind-claude-code-p kind)
      agent-workspace-permission-mode
    (plist-get (alist-get kind agent-workspace-kinds) :mode)))

(defun agent-workspace--kind-unheld (kind deny)
  "The rules of DENY KIND's :rules don't hold in any mode (its :holds).
All of DENY for a kind without :rules, none for one without :holds.
Gemini CLI's of (\"Bash(git push:*)\" \"Edit(docs/**)\") are
\(\"Edit(docs/**)\")."
  (let ((holds (agent-workspace--kind-get kind :holds)))
    (cond ((not (agent-workspace--kind-get kind :rules)) deny)
          (holds (seq-remove holds deny)))))

(defun agent-workspace-kind-holds (kind &optional deny)
  "How KIND holds a role's tools and DENY, a symbol.
`own': itself (its :rules in `agent-workspace-kinds': Claude Code's
options, another's own settings); `asked': its agents start in a mode
that asks before each tool (its :asking-mode), each request answered by
them (`agent-workspace-session-rules-function', else by you), for a
kind without :rules or a rule of DENY they don't hold (its :holds:
Gemini CLI's, an edit's path); nil: neither, only what it asks of
itself answered by them."
  (let ((asking (agent-workspace--kind-get kind :asking-mode)))
    (cond ((and (agent-workspace--kind-get kind :rules)
                (not (and asking (agent-workspace--kind-unheld kind deny))))
           'own)
          (asking 'asked))))

(defun agent-workspace-role-mode (role kind)
  "The mode ROLE's agents of KIND start in, none chosen of their own.
ROLE's mode:, if KIND is ROLE's (its modes aren't another's), else KIND's
:asking-mode if ROLE is denied what KIND doesn't hold itself
\(`agent-workspace-kind-holds'), as every role but a lead's is
\(`agent-workspace--role-deny'), else KIND's
\(`agent-workspace-kind-mode'); nil: its agent's own default."
  (or (and (eq kind (agent-workspace-role-kind role)) (plist-get role :mode))
      (when-let* ((deny (agent-workspace--role-deny role))
                  ((eq (agent-workspace-kind-holds kind deny) 'asked)))
        (agent-workspace--kind-get kind :asking-mode))
      (agent-workspace-kind-mode kind)))

(defun agent-workspace-role-kind (role)
  "ROLE's kind (a plist): its kind:, else `agent-workspace-kind'."
  (or (plist-get role :kind) agent-workspace-kind))

(defun agent-workspace-role-model (role kind)
  "The model ROLE's agents of KIND run, none chosen of their own.
ROLE's model:, but a Claude Code one (a starter's haiku) only for Claude
Code: nil, its agent's own default."
  (when-let* ((model (plist-get role :model))
              ((or (agent-workspace-kind-claude-code-p kind)
                   (not (agent-workspace--model-p model)))))
    model))

(defun agent-workspace-role (agent)
  "AGENT's role, a plist (see `agent-workspace-role-function')."
  (funcall agent-workspace-role-function
           (agent-workspace-agent-project agent)
           (agent-workspace-agent-role agent)))

(defun agent-workspace--own-or-role-s (agent own role-s)
  "OWN, AGENT's own setting, else its role's; nil: its agent's default.
ROLE-S: a function of its role (a plist), the role's; called only for it.
OWN \"inherit\" (chosen over its role's): that default, not its role's."
  (cond ((equal own "inherit") nil)
        (own)
        (t (funcall role-s (agent-workspace--role-on agent)))))

(defun agent-workspace-model-of (agent)
  "The model AGENT runs: its own, else its role's; nil: its agent's default.
Its own \"inherit\" (chosen over a role's model): that default, not its
role's.  Its role's only if its kind takes it (`agent-workspace-role-model');
its own whatever its name."
  (agent-workspace--own-or-role-s
   agent (agent-workspace-agent-model agent)
   (lambda (role) (agent-workspace-role-model role (agent-workspace-agent-kind agent)))))

(defun agent-workspace-effort-of (agent)
  "The effort AGENT's session starts at: its own, else its role's.
\"low\", say, a level of its agent's; nil: its agent's default.  Its own
\"inherit\" (chosen over a role's effort): that default, not its role's."
  (agent-workspace--own-or-role-s agent (agent-workspace-agent-effort agent)
                                  (lambda (role) (plist-get role :effort))))

(defun agent-workspace--kind-set (agent kind &optional model)
  "AGENT of KIND, on MODEL (nil: its role's).
Its own mode, model and effort, the old kind's, dropped."
  (setf (agent-workspace-agent-kind agent) kind
        (agent-workspace-agent-model agent) model
        (agent-workspace-agent-mode agent) nil
        (agent-workspace-agent-effort agent) nil))

(defun agent-workspace--follow-role-kind (agent)
  "AGENT's kind its role's (its kind:, else `agent-workspace-kind').

AGENT's kind its role's (its kind:, else `agent-workspace-kind'), unless
one was given it: after its role changed, or its role file's kind.  A kind
changed: its own mode, model and effort, the old kind's, dropped."
  (unless (agent-workspace-agent-kind-given agent)
    (let ((kind (agent-workspace-role-kind (agent-workspace-role agent))))
      (unless (eq kind (agent-workspace-agent-kind agent))
        (agent-workspace--kind-set agent kind)))))

;; WHAT A KIND OFFERS
;; The models and modes an agent program has change often, and come from your
;; account: a session of a kind says its own as it starts (ACP's config
;; options), and they're kept for that kind, in the project's offered.json,
;; for when you pick one (e, C-u c). Until a kind has said them, the ones
;; known (`agent-workspace-kind-models', `agent-workspace-kind-modes'). Role
;; files and crew.json are checked against those known, never against these.

(defconst agent-workspace--kind-offers-file ".agent-shell/agent-workspace/offered.json"
  "Where a project keeps the models and modes each kind of agent offers.
Relative to the project.")

(defvar agent-workspace--kind-offers (make-hash-table :test #'equal)
  "A project to what its sessions offered, an alist, read from its file once.
As its offered.json has it: ((codex (models \"gpt-6\") (modes \"agent\"))).")

(defun agent-workspace--kind-offers-read (project)
  "What PROJECT's offered.json has, as `agent-workspace--kind-offers' keeps it.
What isn't as it's written there is left out."
  (let ((file (expand-file-name agent-workspace--kind-offers-file project)))
    (when (file-exists-p file)
      (condition-case err
          (cl-loop for (kind . lists) in (with-temp-buffer
                                           (let ((coding-system-for-read 'utf-8))
                                             (insert-file-contents file))
                                           (json-parse-buffer :object-type 'alist :array-type 'list :null-object nil))
                   collect (cons kind (cl-loop for (key . values) in lists
                                               collect (cons key (seq-filter #'stringp values)))))
        (error (display-warning 'agent-workspace
                                (format "%s: %s: what the agents offer is known again as each starts" file
                                        (error-message-string err)))
               nil)))))

(defun agent-workspace--kind-offers-all (project)
  "What PROJECT's sessions offered (`agent-workspace--kind-offers')."
  (let* ((key (agent-workspace--root project))
         (all (gethash key agent-workspace--kind-offers :unread)))
    (if (eq all :unread)
        (puthash key (agent-workspace--kind-offers-read key) agent-workspace--kind-offers)
      all)))

(defun agent-workspace--kind-offers-save (project)
  "What PROJECT's sessions offered written to its offered.json."
  (let ((file (expand-file-name agent-workspace--kind-offers-file (agent-workspace--root project)))
        (coding-system-for-write 'utf-8-unix))
    (make-directory (file-name-directory file) t)
    (write-region
     (concat (json-serialize
              (cl-loop for (kind . lists) in (agent-workspace--kind-offers-all project)
                       collect (cons kind (cl-loop for (key . values) in lists
                                                   collect (cons key (vconcat values))))))
             "\n")
     nil file nil 'silent)))

(defun agent-workspace--session-values (agent category)
  "The values AGENT's session offers for its option of CATEGORY, or nil.
CATEGORY is ACP's: \"model\", \"mode\" or \"thought_level\".  nil while its
session starts, without such an option, or with several."
  (when-let* ((buffer (agent-workspace-agent-buffer agent))
              ((buffer-live-p buffer))
              ;; None in an older agent-shell.
              ((fboundp 'agent-shell-config-option))
              ;; An error while it starts, and for several such options.
              (option (condition-case nil
                          (agent-shell-config-option :shell-buffer buffer :category category)
                        (error nil))))
    (mapcar (lambda (value) (alist-get :value value)) (alist-get :options option))))

(defun agent-workspace--kind-offers-learn (agent)
  "Keep the models and modes AGENT's session, just started, offers.
Its kind's in their place; a list it doesn't say stays as it was."
  (let* ((project (agent-workspace-agent-project agent))
         (all (agent-workspace--kind-offers-all project))
         (had (alist-get (agent-workspace-agent-kind agent) all))
         (now (copy-alist had)))
    (pcase-dolist (`(,key . ,category) '((models . "model") (modes . "mode")))
      (when-let* ((values (agent-workspace--session-values agent category)))
        (setf (alist-get key now) values)))
    (unless (equal now had)
      (setf (alist-get (agent-workspace-agent-kind agent) all) now)
      (puthash (agent-workspace--root project) all agent-workspace--kind-offers)
      (condition-case err
          (agent-workspace--kind-offers-save project)
        (file-error (display-warning 'agent-workspace (error-message-string err)))))))

(defun agent-workspace--kind-offers-get (project kind key)
  "KIND's KEY, `models' or `modes', as PROJECT's last session of it said, or nil."
  (alist-get key (alist-get kind (agent-workspace--kind-offers-all project))))

(defun agent-workspace-offered-models (project kind)
  "The models to pick from for KIND's agents in PROJECT.
Those its last session there said, else those known
\(`agent-workspace-kind-models'); nil: none known."
  (or (agent-workspace--kind-offers-get project kind 'models)
      (agent-workspace-kind-models kind)))

(defun agent-workspace-offered-modes (project kind)
  "The permission modes to pick from for KIND's agents in PROJECT.
Those its last session there said, else those known
\(`agent-workspace-kind-modes'); nil: none known.  Of Claude Code's, only
those known: crew.json is refused an agent with another."
  (let ((offered (agent-workspace--kind-offers-get project kind 'modes))
        (known (agent-workspace-kind-modes kind)))
    (or (if (agent-workspace-kind-claude-code-p kind)
            (seq-filter (lambda (mode) (member mode known)) offered)
          offered)
        known)))

(defun agent-workspace--bare-role (_project name)
  "A role named NAME, with nothing of its own (before roles are defined)."
  (list :name name))

;; ====== THE CREWS ======

(defun agent-workspace-project (&optional directory)
  "The project of DIRECTORY (default: `default-directory'):
its git repository's main checkout (from one of its worktrees too), or
nil.  In an agent's buffer, its crew's project."
  (if-let* ((agent (and (not directory) (agent-workspace-buffer-agent))))
      (agent-workspace-agent-project agent)
    (let ((default-directory (file-name-as-directory
                              (expand-file-name (or directory default-directory)))))
      (when-let* ((common (and (file-directory-p default-directory)
                               (agent-workspace--git-line "rev-parse" "--path-format=absolute"
                                                          "--git-common-dir"))))
        ;; The common folder is the main checkout's .git (a bare repository
        ;; has none: no crew).
        (when (equal (file-name-nondirectory (directory-file-name common)) ".git")
          (file-name-as-directory (file-truename (file-name-directory (directory-file-name common)))))))))

(defun agent-workspace--git-line (&rest args)
  "The first line git prints for ARGS in `default-directory'.

The first line git prints for ARGS in `default-directory', or nil if it
fails."
  (with-temp-buffer
    (when (eql 0 (apply #'process-file "git" nil '(t nil) nil args))
      (goto-char (point-min))
      (let ((line (buffer-substring-no-properties (point) (line-end-position))))
        (unless (string-empty-p line) line)))))

(defun agent-workspace--root (project)
  "PROJECT as the crews' key: its folder's true name, with a slash.
A crew's key is its own, no file looked at: this is called a few times
for each line drawn, and `file-truename' reads each of its folders (in a
tick, every second of a turn, most of its time)."
  (if (not (eq (gethash project agent-workspace--crews :none) :none))
      project
    (file-name-as-directory (file-truename (expand-file-name project)))))

(defun agent-workspace-agents (&optional project)
  "PROJECT's crew (default: the current project's):
its agents, in the order they were made."
  (when-let* ((project (or project (agent-workspace-project))))
    (gethash (agent-workspace--root project) agent-workspace--crews)))

(defun agent-workspace--in-crew-p (agent)
  "Non-nil if AGENT is in its crew (not closed, nor forgotten)."
  (memq agent (agent-workspace-agents (agent-workspace-agent-project agent))))

(defun agent-workspace-agent (name &optional project)
  "The agent named NAME in PROJECT's crew (default: the current project's)."
  (seq-find (lambda (agent) (equal (agent-workspace-agent-name agent) name))
            (agent-workspace-agents project)))

(defun agent-workspace-read-agent (prompt &optional project)
  "An agent of PROJECT's crew (default: the current project's).

An agent of PROJECT's crew (default: the current project's), read in the
minibuffer with PROMPT; the buffer's own agent (its session's, its
worktree's) offered first."
  (let* ((agents (or (agent-workspace-agents project) (user-error "No crew here")))
         (own (or (agent-workspace-buffer-agent)
                  (and (fboundp 'agent-workspace-file-agent) (agent-workspace-file-agent))))
         (name (completing-read prompt (mapcar #'agent-workspace-agent-name agents) nil t nil nil
                                (and (memq own agents) (agent-workspace-agent-name own)))))
    (seq-find (lambda (agent) (equal (agent-workspace-agent-name agent) name)) agents)))

(defun agent-workspace-crews ()
  "The projects with a crew."
  (hash-table-keys agent-workspace--crews))

(defvar-local agent-workspace--agent nil
  "In an agent's session (and the app's buffers drawing it): the agent.")
;; A major mode run again in the buffer keeps it (its header line is drawn
;; from it).
(put 'agent-workspace--agent 'permanent-local t)

(defun agent-workspace-buffer-agent (&optional buffer)
  "The agent of BUFFER (default: the current one), or nil."
  (buffer-local-value 'agent-workspace--agent (or buffer (current-buffer))))

;; ====== THE STATES ======
;; waking (its session starting), desk (at the desk: waiting for you), working,
;; hand (its hand raised: a permission, a question), done (its turn over,
;; until you look: its pane shown), waiting (its turn over, work of it still
;; running in the background: background.el), nap (napping: its loop is on, and
;; no issue is ready for it: coordinator-dispatch.el), stuck (an error), asleep
;; (its session stopped by you: Z wakes it), home (gone home: killed, or its
;; process ended).

(defconst agent-workspace-states '(waking desk working hand done waiting nap stuck asleep home)
  "An agent's states (see above).")

(defun agent-workspace-live-p (agent)
  "Non-nil if AGENT's session runs.

Non-nil if AGENT's session runs (gone home, its buffer may stay: what it
said before its process ended)."
  (and (buffer-live-p (agent-workspace-agent-buffer agent))
       (not (memq (agent-workspace-agent-state agent) '(home asleep)))))

(defun agent-workspace--up-p (agent)
  "Non-nil if AGENT's session runs, or starts once what it waits for is there.
bd's answer, or its place on another machine.
What's sent to it then waits for it (`agent-workspace--once-started')."
  (or (agent-workspace-live-p agent) (agent-workspace--start-asked-p agent)))

(defun agent-workspace--set-state (agent state &optional why)
  "AGENT now in STATE, said to the hooks if it changed.
WHY, in words, if known: why its session ended by itself, for `home'."
  (let ((old (agent-workspace-agent-state agent)))
    (unless (memq state '(hand)) (setf (agent-workspace-agent-ask agent) nil))
    (unless (eq state 'stuck) (setf (agent-workspace-agent-error agent) why))
    (unless (memq state '(working hand)) (setf (agent-workspace-agent-since agent) nil))
    (unless (eq old state)
      (when (and (memq old '(working hand)) (not (memq state '(working hand))))
        (agent-workspace--turn-ended agent))
      (setf (agent-workspace-agent-state agent) state)
      (agent-workspace--run-hook agent-workspace--state-change-handlers 'agent-workspace-state-change-functions agent old state)
      (agent-workspace--changed agent 'state))))

(defun agent-workspace--changed (agent what)
  "Say to `agent-workspace-change-functions' that WHAT changed in AGENT."
  (agent-workspace--run-hook agent-workspace--change-handlers 'agent-workspace-change-functions agent what))

(defvar agent-workspace--changes-held nil
  "While an agent's session starts: what changed in the crews' agents.
A list, its first element t, then (AGENT . WHAT) each, the last first:
their apps drawn once for all of it, as it's over
\(`agent-workspace--drawn-once').  nil: drawn at each change.")

(defvar agent-workspace--giving (make-hash-table :test #'eq :weakness 'key)
  "An agent to the issue being given it: (ID TIMER SLOW FOR).
By you or the coordinator, bd then git asked in the background meanwhile.
TIMER: its line says so once `agent-workspace--giving-slow' seconds
passed; SLOW: they have; FOR: what it waits for, \"waiting for bd\".")

(defconst agent-workspace--giving-slow 3
  "Seconds after which an agent being given an issue says it waits for bd.")

(defun agent-workspace--giving-id (agent)
  "The id of the issue being given to AGENT, not its yet, or nil."
  (car (gethash agent agent-workspace--giving)))

(defun agent-workspace--giving-put (agent id)
  "Note that issue ID is being given to AGENT: what its state says.  nil: none."
  (let ((was (gethash agent agent-workspace--giving)))
    (unless (equal id (car was))
      (when (nth 1 was)
        (cancel-timer (nth 1 was)))
      (if (not id)
          (remhash agent agent-workspace--giving)
        (let ((entry (list id nil nil "waiting for bd")))
          (puthash agent entry agent-workspace--giving)
          (setcar (cdr entry)
                  (run-at-time agent-workspace--giving-slow nil
                               (lambda ()
                                 (when (eq entry (gethash agent agent-workspace--giving))
                                   (setcar (cddr entry) t)
                                   (agent-workspace--changed agent 'giving)))))))
      (agent-workspace--changed agent 'giving))))

(defun agent-workspace--giving-for (agent for)
  "Note that the issue being given to AGENT waits FOR this now."
  (when-let* ((entry (gethash agent agent-workspace--giving)))
    (setf (nth 3 entry) for)
    (when (nth 2 entry)
      (agent-workspace--changed agent 'giving))))

(defun agent-workspace--giving-text (agent)
  "What's said of the issue being given to AGENT, or nil: none.
\"being given proj-a1b\"; taking long, \"being given proj-a1b: waiting
for bd\", or \"opening its branch\"."
  (pcase (gethash agent agent-workspace--giving)
    (`(,id ,_ ,slow ,for) (concat "being given " id (and slow (concat ": " for))))))

(defvar agent-workspace--bd-waits (make-hash-table :test #'eq :weakness 'key)
  "An agent that goes on once bd has answered, no issue being given it.
Its session starting, tried again after a failure, its crew resumed; or once
its place on another machine is prepared.  To (TIMER SLOW FOR), as in
`agent-workspace--giving'.")

(defun agent-workspace--bd-wait-put (agent on)
  "Note that AGENT waits for bd to go on, or not (ON nil): what its line says.
ON a string: what it waits for, \"waiting for bd\" by default."
  (let ((was (gethash agent agent-workspace--bd-waits)))
    (when was
      (cancel-timer (car was))
      (remhash agent agent-workspace--bd-waits))
    (when on
      (let ((entry (list nil nil (if (stringp on) on "waiting for bd"))))
        (puthash agent entry agent-workspace--bd-waits)
        (setcar entry (run-at-time agent-workspace--giving-slow nil
                                   (lambda ()
                                     (when (eq entry (gethash agent agent-workspace--bd-waits))
                                       (setcar (cdr entry) t)
                                       (agent-workspace--changed agent 'giving)))))))
    (when (and (nth 1 was) (not on))
      (agent-workspace--changed agent 'giving))))

;; WHILE ITS WORKTREE IS MADE
;; An agent whose worktree is made in the background (`agent-workspace-create'
;; with THEN, crew.json's: `agent-workspace--restore') is in the crew, waking,
;; without a worktree nor a session; one made for an issue has it claimed
;; first, and its branch opened after.
;; Meanwhile: sent something, it gets it once its session is there; given an
;; issue, renamed, its role changed: refused, saying why.  Put to sleep or
;; killed: so at once, its worktree there once made, no session started; woken
;; again, its session starts then.
;; Forgotten: out of the crew at once, its worktree gone once it's made (git
;; stopped midway would leave half of one), unless it holds work nobody was
;; shown: one it had before, moved, isn't seen until then.

(defvar agent-workspace--making (make-hash-table :test #'eq)
  "An agent to its worktree being made in the background, a plist.
:dir, its folder; :timer, its line says so once
`agent-workspace--giving-slow' seconds passed; :slow, they have; :forget,
what becomes of it once made (`remove', `tidy' or `keep'), its agent
forgotten meanwhile; :shown, the work it was known to hold then
\(`agent-workspace-worktree-work'); :then, called once it's gone; :waits and
:texts, what it was sent meanwhile, as in `agent-workspace--starts-asked'.")

(defun agent-workspace--making-p (agent)
  "Non-nil if AGENT's worktree is being made in the background."
  (and (gethash agent agent-workspace--making) t))

(defun agent-workspace--making-in (dir &optional but)
  "The agent whose worktree is being made in the background in DIR, or nil.
BUT: another than this one."
  (cl-loop for agent being the hash-keys of agent-workspace--making using (hash-values making)
           when (and (equal (plist-get making :dir) dir) (not (eq agent but))) return agent))

(defun agent-workspace--making-put (agent dir)
  "Note that AGENT's worktree is being made in DIR; nil: no longer."
  (when-let* ((was (gethash agent agent-workspace--making)))
    (cancel-timer (plist-get was :timer))
    ;; What it was sent meanwhile: once its session starts, or it's gone.
    (when-let* ((waits (reverse (plist-get was :waits))))
      (run-at-time 0 nil #'mapc #'agent-workspace--once-started-run waits)))
  (if (not dir)
      (remhash agent agent-workspace--making)
    (let ((making (list :dir dir :timer nil :slow nil :forget nil :shown nil :then nil)))
      (puthash agent making agent-workspace--making)
      (plist-put making :timer
                 (run-at-time agent-workspace--giving-slow nil
                              (lambda ()
                                (when (eq making (gethash agent agent-workspace--making))
                                  (plist-put making :slow t)
                                  (agent-workspace--changed agent 'making))))))))

;; WHILE ITS WORKTREE IS REMOVED
;; An agent forgotten with THEN (`agent-workspace-forget': X, scaling, one made
;; for a job done) is out of the crew at once, git removing its worktrees and
;; branches in the background.  Meanwhile its name isn't free: an agent made
;; with it is refused, saying why; crew.json's waits.  What it holds is looked
;; at again right before: work nobody was shown is kept, and said.  Emacs
;; quitting waits for it, for a while: git stopped midway would leave half of
;; a worktree.

(defvar agent-workspace--removing (make-hash-table :test #'eq)
  "An agent, out of its crew, to its worktree's folder being removed.
In the background; t if it has none.")

(defun agent-workspace--removing-p (project name &optional dir)
  "Non-nil if a worktree of an agent NAME, forgotten, is being removed.
Of PROJECT's crew; or one in DIR."
  (cl-loop with root = (agent-workspace--root project)
           for agent being the hash-keys of agent-workspace--removing using (hash-values folder)
           thereis (or (and dir (equal folder dir))
                       (and (equal (agent-workspace-agent-name agent) name)
                            (equal (agent-workspace-agent-project agent) root)))))

(defun agent-workspace--removing-wait (seconds)
  "Wait until no worktree is being removed, for SECONDS at most."
  (let ((deadline (+ (float-time) seconds)))
    (while (and (not (hash-table-empty-p agent-workspace--removing))
                (< (float-time) deadline))
      (accept-process-output nil 0.05))))

(defvar agent-workspace--git-known nil
  "What git said of a project while an agent of it is made or started.
\(:project PROJECT :main BRANCH :worktrees WORKTREES), asked once then:
`agent-workspace-main-branch', `agent-workspace--worktrees'.")

(defmacro agent-workspace--with-git-known (project &rest body)
  "BODY, git asked once in it for PROJECT's main branch and its worktrees."
  (declare (indent 1) (debug t))
  (let ((root (make-symbol "root")))
    `(let* ((,root (file-name-as-directory ,project))
            (agent-workspace--git-known (if (equal (plist-get agent-workspace--git-known :project) ,root)
                                            agent-workspace--git-known
                                          (list :project ,root))))
       ,@body)))

(defun agent-workspace--git-said (project key)
  "What git said of PROJECT for KEY (`agent-workspace--git-known')."
  (and (equal (plist-get agent-workspace--git-known :project) (file-name-as-directory project))
       (plist-get agent-workspace--git-known key)))

(defun agent-workspace--git-know (project key value)
  "VALUE, what git said of PROJECT for KEY, kept while it's of use.  VALUE."
  (when (equal (plist-get agent-workspace--git-known :project) (file-name-as-directory project))
    (plist-put agent-workspace--git-known key value))
  value)

(defun agent-workspace-state-text (agent)
  "What AGENT's state says, in words:
\"working on proj-a1b\", \"wants to run npm install\", \"at the desk\",
\"napping: nothing to do\"...  The same words for every role.  An issue
being given it: \"being given proj-a1b\" at rest, else after its state's
\(\"working on proj-a1b, being given proj-c2d\").  Waiting long for bd:
\"waking up: waiting for bd\"."
  (let ((text (concat (agent-workspace--state-text agent)
                      (pcase (gethash agent agent-workspace--bd-waits)
                        (`(,_ ,(pred identity) ,for) (concat ": " for)))))
        (giving (agent-workspace--giving-text agent)))
    (cond ((not giving) text)
          ((memq (agent-workspace-agent-state agent) '(desk done nap)) giving)
          (t (concat text ", " giving)))))

(defun agent-workspace--state-text (agent)
  "What AGENT's state alone says, in words (`agent-workspace-state-text')."
  (pcase (agent-workspace-agent-state agent)
    ('waking (if (and (plist-get (gethash agent agent-workspace--making) :slow)
                      ;; Its issue being claimed first: that's said.
                      (not (agent-workspace--giving-id agent)))
                 "waking up: making its worktree"
               "waking up"))
    ('desk "at the desk")
    ('working (if-let* ((issue (agent-workspace-agent-issue agent)))
                  (format "working on %s" issue)
                "working"))
    ('hand (agent-workspace--ask-text (agent-workspace-agent-ask agent)))
    ('done "done, have a look")
    ('waiting (format "waiting on %s" (agent-workspace--background-words agent)))
    ('nap "napping: nothing to do")
    ('stuck (if-let* ((issue (agent-workspace-agent-issue agent)))
                (format "stuck on %s" issue)
              "stuck"))
    ('asleep "asleep")
    ('home "gone home")))

(defun agent-workspace--ask-text (ask)
  "What a raised hand, ASK, wants, in words."
  (let ((title (plist-get ask :title)))
    (pcase (plist-get ask :kind)
      ('permission
       (if title
           (format "wants to %s %s"
                   (pcase (plist-get ask :tool-kind)
                     ("execute" "run") ("edit" "edit") ("delete" "delete") ("move" "move")
                     ("fetch" "fetch") ("read" "read") (_ "use"))
                   title)
         "wants your permission"))
      (_ (if title (format "asks: %s" title) "asks you something")))))

;; ====== TURNS IT STARTS BY ITSELF ======
;; A turn starts with a prompt (input-submitted) and ends with its answer
;; (turn-complete). An agent woken by a background task it left running (a
;; command, a monitor: Claude Code's task notification) has neither: its
;; updates come while it rests. The first starts its turn (working, timed
;; from then); the turn is over at its model's result, where its kind's
;; adapter says it (its :turn-end-meta in `agent-workspace-kinds', a key of a
;; usage update's _meta: claude-agent-acp's _claude/origin; ACP itself says
;; nothing of it), or once its session has been quiet for
;; `agent-workspace-quiet-turn' seconds, no tool of it running (a kind
;; without one always so). Over, it's
;; said as a prompt's answer is: agent-shell's turn-complete, emitted in its
;; session, for all that follows its turns (its state here, the room's
;; reply line, its notification, Agent UI's questions waiting: one asked
;; raises its hand). Updates just after a turn's end are its late ones; a
;; subagent's (where its kind's adapter says whose, its :subagent-meta:
;; Claude Code's; another agent's can't be told, ACP saying nothing of
;; subagents: they're its own), or a
;; background command's end (its terminal's exit), aren't the agent at work:
;; none starts a turn. (A second turn of its own that
;; follows at once, a task notification queued, starts at its first update
;; past those 2 s: done till then.)
;;
;; Its hand raised for a question on its canvas (asked at its turn's end:
;; its answer is a prompt) stays raised through such a turn: it still asks
;; you, and isn't free (for an issue, the inbox). A hand of the turn's own (a
;; permission) replacing it, then answered: the question asked again at the
;; turn's end, if it still waits.

(defcustom agent-workspace-quiet-turn 120
  "Seconds an agent's session stays quiet, no tool of it running.

Seconds an agent's session stays quiet, no tool of it running, before a
turn it started by itself (woken by a background task) is taken as over,
when nothing said so."
  :type 'number
  :group 'agent-workspace)

(defconst agent-workspace--turn-late 2
  "Seconds after a turn's end when its session's updates are late ones:
of that turn, not a turn starting.")

(defvar agent-workspace--self-turns (make-hash-table :test #'eq :weakness 'key)
  "The agents in a turn they started by themselves, to a plist:
:timer (its quiet stretch's), :heard (when its last update came, a
`float-time'), :open (the ids of its tool calls running), :ask (the
question on its canvas its hand was raised for as the turn started, or
nil).")

(defvar agent-workspace--turn-ends (make-hash-table :test #'eq :weakness 'key)
  "When each agent's last turn in its session ended, a `float-time'.
None: its session has had no turn (a session starting forgets it).")

(defun agent-workspace--turn-ended (agent)
  "AGENT's turn ended (it worked or had its hand raised, now neither):
noted, a turn it started by itself over."
  (puthash agent (float-time) agent-workspace--turn-ends)
  (agent-workspace--self-turn-stop agent))

(defun agent-workspace--self-turn-stop (agent)
  "AGENT no longer in a turn it started by itself:
its quiet stretch's timer cancelled.  Its state as it is."
  (when-let* ((self (gethash agent agent-workspace--self-turns)))
    (when-let* ((timer (plist-get self :timer)))
      (cancel-timer timer))
    (remhash agent agent-workspace--self-turns)))

(defun agent-workspace--canvas-hand-p (agent)
  "Non-nil if AGENT's hand is raised for a question on its canvas.

Non-nil if AGENT's hand is raised for a question on its canvas
\(session.el's `agent-workspace--question-waiting'): its answer is a
prompt, never an update of its turn."
  (and (eq (agent-workspace-agent-state agent) 'hand)
       (plist-member (agent-workspace-agent-ask agent) :canvas)))

(defun agent-workspace--self-turn-can-start-p (agent)
  "Non-nil if a turn of AGENT's own can start:
it rests (at the desk, done, waiting, napping), or its hand is raised for
a question on its canvas."
  (or (memq (agent-workspace-agent-state agent) '(desk done waiting nap))
      (agent-workspace--canvas-hand-p agent)))

(defun agent-workspace--in-turn-p (agent)
  "Whether AGENT is in a turn of yours: working, or its hand raised in one.
Not one at rest with its hand up for a question on its canvas, nor in a
turn it started by itself (a background task's): a prompt then starts a
turn of its own, on its issue's branch."
  (and (memq (agent-workspace-agent-state agent) '(working hand))
       (not (agent-workspace--self-turn-can-start-p agent))
       (not (gethash agent agent-workspace--self-turns))))

(defun agent-workspace--self-turn-start (agent)
  "AGENT's turn started by itself:
noted, its quiet stretch waited for, the question on its canvas it asks
kept.  Return its plist (`agent-workspace--self-turns')."
  (agent-workspace--self-turn-stop agent)
  (puthash agent (list :timer (run-at-time agent-workspace-quiet-turn nil
                                           #'agent-workspace--self-turn-quiet agent)
                       :heard (float-time) :open nil
                       :ask (and (agent-workspace--canvas-hand-p agent) (agent-workspace-agent-ask agent)))
           agent-workspace--self-turns))

(defun agent-workspace--update-aside-p (agent event)
  "Non-nil if EVENT, an update of AGENT's session, isn't its agent at work.
A sub-agent's, where its kind's adapter says whose (its :subagent-meta
in `agent-workspace-kinds': claude-agent-acp's parentToolUseId; another
agent's can't be told), or a background command's terminal exiting (its
tool call over long before)."
  (let ((meta (alist-get :meta (alist-get :data event))))
    (or (alist-get 'terminal_exit meta)
        (agent-workspace--meta-get
         meta (agent-workspace--kind-get (agent-workspace-agent-kind agent) :subagent-meta)))))

(defun agent-workspace--self-turn-update (agent event)
  "AGENT's session sent EVENT.

AGENT's session sent EVENT (a tool call's update, a message's chunk, a
hand's answer).  In a turn it started by itself: heard, its tool call noted
running or not.  At rest (`agent-workspace--self-turn-can-start-p'), a turn
it starts by itself, unless EVENT is a hand's answer, late
\(`agent-workspace--turn-late' after its turn's end), or not it at work
\(`agent-workspace--update-aside-p'): working, or its hand for a question
on its canvas kept raised."
  (let ((self (gethash agent agent-workspace--self-turns))
        (what (alist-get :event event)))
    (when (and (not self)
               (memq what '(tool-call-update agent-message-chunk))
               (agent-workspace--self-turn-can-start-p agent)
               (>= (- (float-time) (gethash agent agent-workspace--turn-ends 0))
                   agent-workspace--turn-late)
               (not (agent-workspace--update-aside-p agent event)))
      (setq self (agent-workspace--self-turn-start agent))
      (unless (eq (agent-workspace-agent-state agent) 'hand)
        (setf (agent-workspace-agent-since agent) (float-time))
        (agent-workspace--set-state agent 'working)))
    (when self
      (plist-put self :heard (float-time))
      (when-let* (((eq what 'tool-call-update))
                  ((not (agent-workspace--update-aside-p agent event)))
                  (data (alist-get :data event))
                  (id (alist-get :tool-call-id data)))
        (plist-put self :open
                   (if (member (alist-get :status (alist-get :tool-call data)) '("pending" "in_progress"))
                       (cl-adjoin id (plist-get self :open) :test #'equal)
                     (cl-remove id (plist-get self :open) :test #'equal)))))))

(defun agent-workspace--self-turn-asked (agent)
  "AGENT asks something (a permission, a question) as it rests:
a turn it started by itself, its hand about to be raised (for a question
on its canvas raised already: that one kept, to ask again at the turn's
end).  Its state as it is."
  (if-let* ((self (gethash agent agent-workspace--self-turns)))
      (plist-put self :heard (float-time))
    (when (agent-workspace--self-turn-can-start-p agent)
      (agent-workspace--self-turn-start agent))))

(defun agent-workspace--session-heard (agent)
  "When AGENT's session last heard from its agent.

When AGENT's session last heard from its agent (agent-shell's last
activity: any update, its thinking too), a `float-time', or nil."
  (when-let* ((buffer (agent-workspace-agent-buffer agent))
              ((buffer-live-p buffer))
              ((local-variable-p 'agent-shell--state buffer))
              (time (alist-get :last-activity-time (buffer-local-value 'agent-shell--state buffer))))
    (float-time time)))

(defun agent-workspace--self-turn-quiet (agent)
  "AGENT's quiet stretch's timer, in a turn it started by itself:
the turn over if its session has been quiet `agent-workspace-quiet-turn'
seconds, working (or its hand raised for a question on its canvas), no
tool of it running; else waited for again (its hand raised in the turn,
until it's answered).  No longer at work: forgotten."
  (when-let* ((self (gethash agent agent-workspace--self-turns)))
    (plist-put self :timer nil)
    (let ((state (agent-workspace-agent-state agent))
          (left (- (+ (max (plist-get self :heard) (or (agent-workspace--session-heard agent) 0))
                      agent-workspace-quiet-turn)
                   (float-time))))
      (cond
       ((not (memq state '(working hand)))
        (agent-workspace--self-turn-stop agent))
       ((and (<= left 0)
             (or (eq state 'working) (agent-workspace--canvas-hand-p agent))
             (not (plist-get self :open)))
        (agent-workspace--self-turn-end agent))
       (t
        (plist-put self :timer (run-at-time (if (> left 0) left agent-workspace-quiet-turn) nil
                                            #'agent-workspace--self-turn-quiet agent)))))))

(defun agent-workspace--self-turn-end (agent)
  "AGENT's turn it started by itself is over:
agent-shell's turn-complete emitted in its session, as at a prompt's
answer, for all that follows its turns (here: done, or at the desk if
you're looking at it; its hand for a question on its canvas kept
raised).  Then the question on its canvas it asked as the turn started,
if its hand went down meanwhile and it still waits, asked again (Agent
UI raises a hand only for a question new since the turn before)."
  (when-let* ((self (gethash agent agent-workspace--self-turns)))
    (let ((ask (plist-get self :ask))
          (buffer (agent-workspace-agent-buffer agent)))
      (when (and (buffer-live-p buffer) (fboundp 'agent-shell--emit-event)
                 (local-variable-p 'agent-shell--state buffer))
        (with-current-buffer buffer
          (agent-shell--emit-event
           :event 'turn-complete
           :data (list (cons :stop-reason "end_turn")
                       (cons :usage (alist-get :usage agent-shell--state))
                       (cons :meta '((agent-workspace . "a turn it started by itself")))))))
      ;; No session to say it in (or its subscription gone): over here.
      (when (gethash agent agent-workspace--self-turns)
        (agent-workspace--turn-over agent))
      (when (and ask (not (eq (agent-workspace-agent-state agent) 'hand))
                 (agent-workspace--question-waiting-p agent ask))
        (let ((again (copy-sequence ask)))
          (cl-remf again :key)
          (agent-workspace--raise-hand agent again))))))

(defun agent-workspace--question-waiting-p (agent ask)
  "Non-nil if the question on its canvas ASK (a raised hand's)
is still waiting on AGENT's canvas, unanswered."
  (and (fboundp 'agent-ui-waiting)
       (buffer-live-p (agent-workspace-agent-buffer agent))
       (member (cons (plist-get ask :canvas) (plist-get ask :id))
               (agent-ui-waiting (agent-workspace-agent-buffer agent)))))

(defun agent-workspace--tool-call-description (tool-call)
  "What TOOL-CALL does, in its agent's own words, or nil if it says none.
Claude Code's commands have one, in their input: \"Run the unit tests\".
Nil too if it's only the call's title again."
  (when-let* ((description (seq-find (lambda (text) (and (stringp text) (not (string-blank-p text))))
                                     (let ((input (alist-get :raw-input tool-call)))
                                       (list (alist-get :description tool-call)
                                             ;; Any value, as ACP allows: a string, a vector.
                                             (and (consp input) (alist-get 'description input))))))
              ((not (equal description (alist-get :title tool-call)))))
    (string-trim description)))

(defun agent-workspace--permission-questions (agent tool-call)
  "The questions AGENT asks as a permission, TOOL-CALL's, or nil.
Where its kind asks so (its :question-permission in
`agent-workspace-kinds': Qwen Code's ask_user_question), the questions
of its tool call's input, as Claude Code's AskUserQuestion has them:
a list of alists, each as

  ((question . \"Restore or rebuild?\") (header . \"Next\")
   (options . [((label . \"Restore\")) ((label . \"Rebuild\"))]))"
  (when-let* (((agent-workspace--kind-get (agent-workspace-agent-kind agent) :question-permission))
              (questions (alist-get 'questions (alist-get :raw-input tool-call)))
              ((and (sequencep questions) (not (stringp questions)) (> (length questions) 0))))
    (append questions nil)))

(defun agent-workspace--ask-key (ask)
  "A raised hand's ASK, as the room's entry for it remembers it:
its own key (`agent-workspace--raise-hand')."
  (or (plist-get ask :key)
      (plist-get ask :request-id)
      (and (plist-get ask :id) (format "%s/%s" (plist-get ask :id) (plist-get ask :title)))
      (plist-get ask :title)))

(defun agent-workspace-hand-ask (agent &optional key)
  "What AGENT's raised hand asks, a plist, or nil if its hand isn't raised.

What AGENT's raised hand asks: (:kind permission :title \"npm install\"
:tool-kind \"execute\"...), or :kind question.  It may ask several things
at once, each waiting: the latest, or with KEY, the one KEY names
\(`agent-workspace-hand-keys'), nil if that one no longer waits."
  (when (eq (agent-workspace-agent-state agent) 'hand)
    (let* ((latest (agent-workspace-agent-ask agent))
           (ask latest))
      (when key
        (while (and ask (not (equal (agent-workspace--ask-key ask) key)))
          (setq ask (plist-get ask :under))))
      (and ask
           (or (eq ask latest) (agent-workspace--ask-waits-p agent ask))
           ask))))

(defun agent-workspace-hand-keys (agent)
  "The keys of all AGENT's raised hand asks that wait, the oldest first.
Nil if its hand isn't raised."
  (let ((ask (agent-workspace-hand-ask agent))
        keys)
    (while ask
      (let ((key (agent-workspace--ask-key ask)))
        (when (agent-workspace-hand-ask agent key)
          (push key keys)))
      (setq ask (plist-get ask :under)))
    keys))

(defun agent-workspace--session-question (agent &optional key)
  "AGENT's raised hand's question in its session, if it still waits.
KEY: what its hand KEY names asks (`agent-workspace-hand-ask').

AGENT's raised hand's question in its session (agent-shell's form, an
elicitation: Claude Code's AskUserQuestion's, an MCP server's), if it
still waits unanswered: (STATE ELICITATION), STATE its session's
variable `agent-shell--state', ELICITATION agent-shell's alist, as

  ((:id . 4) (:message . \"Restore or rebuild?\")
   (:fields ((:key . \"question_0\") (:type . single-select) ...) ...)
   (:values ...) (:status . pending))

Else nil: its hand down, raised for something else, or the form
answered."
  (when-let* ((ask (agent-workspace-hand-ask agent key)))
    (agent-workspace--ask-form agent ask)))

(defun agent-workspace--ask-form (agent ask)
  "The form in AGENT's session ASK (a raised hand's) is for, if it waits.
\(STATE ELICITATION), as `agent-workspace--session-question' says."
  (when-let* (((eq (plist-get ask :kind) 'question))
              (id (plist-get ask :request-id))
              (buffer (agent-workspace-agent-buffer agent))
              ((buffer-live-p buffer))
              ((local-variable-p 'agent-shell--state buffer)))
    (let ((state (buffer-local-value 'agent-shell--state buffer)))
      (when (fboundp 'agent-shell-elicitation--get)
        (when-let* ((elicitation (agent-shell-elicitation--get state id))
                    ((eq (alist-get :status elicitation) 'pending)))
          (list state elicitation))))))

(defun agent-workspace--ask-tool-call (agent ask)
  "The id of the tool call ASK, a hand of AGENT's, asks a permission for.
A permission, or questions asked as one.  Nil if it no longer waits: its
tool call in AGENT's session keeps its :permission-request-id until it's
answered or cancelled."
  (when-let* (((or (eq (plist-get ask :kind) 'permission) (plist-get ask :questions)))
              (id (plist-get ask :request-id))
              (buffer (agent-workspace-agent-buffer agent))
              ((buffer-live-p buffer))
              ((local-variable-p 'agent-shell--state buffer)))
    (car (seq-find (lambda (tool-call) (equal (alist-get :permission-request-id (cdr tool-call)) id))
                   (alist-get :tool-calls (buffer-local-value 'agent-shell--state buffer))))))

(defun agent-workspace--ask-waits-p (agent ask)
  "Non-nil if ASK, a hand of AGENT's, still waits for you in its session:
its permission or its form there, not answered."
  (or (agent-workspace--ask-tool-call agent ask)
      (agent-workspace--ask-form agent ask)))

(defun agent-workspace--ask-left (agent ask)
  "What still waits of ASK, a hand of AGENT's, and of those under it.
ASK itself if all do, else one without those answered; nil if none."
  (when ask
    (let* ((under (plist-get ask :under))
           (left (agent-workspace--ask-left agent under)))
      (cond ((not (agent-workspace--ask-waits-p agent ask)) left)
            ((eq left under) ask)
            (t (plist-put (copy-sequence ask) :under left))))))

(defun agent-workspace--hand-still-asks-p (agent)
  "Non-nil if AGENT's raised hand still waits for you in its session.
Of all it asks (each under the one asked after it, its :under), those
answered go, said (`agent-workspace-change-functions'): the others wait
on, their keys the ones they had."
  (when (eq (agent-workspace-agent-state agent) 'hand)
    (let* ((asked (agent-workspace-agent-ask agent))
           (left (agent-workspace--ask-left agent asked)))
      (when (and left (not (eq left asked)))
        (setf (agent-workspace-agent-ask agent) left)
        (agent-workspace--changed agent 'state))
      left)))

;; ====== EVENTS ======
;; agent-shell's events (session.el subscribes to them all) move an agent
;; from state to state.

(defun agent-workspace--event (agent event)
  "AGENT's session emitted EVENT.

AGENT's session emitted EVENT (agent-shell's: an alist with :event and
:data): its state follows."
  (let ((state (agent-workspace-agent-state agent))
        (data (alist-get :data event)))
    (pcase (alist-get :event event)
      ((or 'init-started 'init-client 'init-subscriptions 'init-handshake 'init-authenticate
           'init-session 'init-model 'init-session-mode 'init-config-options)
       (unless (memq state '(working hand))
         (agent-workspace--set-state agent 'waking)))
      ;; Not prompt-ready: its prompt shows before its model and mode are set.
      ('init-finished
       (when (eq state 'waking)
         (agent-workspace--set-state agent 'desk))
       (agent-workspace--kind-offers-learn agent))
      ('input-submitted
       ;; Its branch first (worktree.el), before its agent gets the prompt:
       ;; the issue's it was given while it worked, or one made for it at rest.
       ;; Not for a steer into a turn of yours running (working, its hand
       ;; raised in it): that turn goes on on its branch.
       (agent-workspace--turn-branch agent (alist-get :prompt data) (agent-workspace--in-turn-p agent))
       ;; A turn starts: its time counts from here, a raised hand and its
       ;; answer don't reset it.
       (unless (memq state '(working hand))
         (setf (agent-workspace-agent-since agent) (float-time)))
       ;; Into a turn it started by itself: that turn is now your prompt's,
       ;; over at its turn-complete.
       (agent-workspace--self-turn-stop agent)
       ;; Its session's first: what runs under it already isn't its work.
       (agent-workspace--background-prompted agent)
       ;; Its question or permission in its session still waits (a prompt
       ;; steered into the turn asking it): its hand stays raised, it still
       ;; asks you.
       (unless (agent-workspace--hand-still-asks-p agent)
         (agent-workspace--set-state agent 'working)))
      ((or 'tool-call-update 'agent-message-chunk 'permission-response 'elicitation-response)
       ;; A hand answered: back to work. Not one for a question on its
       ;; canvas: its answer is a prompt; these are a turn it started by
       ;; itself meanwhile. Nor one for its question or permission in its
       ;; session still waiting: an update of the turn asking it (another
       ;; tool call's, run alongside) isn't its answer.
       (when (and (eq state 'hand) (not (agent-workspace--canvas-hand-p agent))
                  (not (agent-workspace--hand-still-asks-p agent)))
         (let ((since (agent-workspace-agent-since agent)))
           (agent-workspace--set-state agent 'working)
           (setf (agent-workspace-agent-since agent) since)))
       ;; At rest, a turn it starts by itself (but an answer, an update
       ;; late after its turn's end, or a sub-agent's: it waits on that one,
       ;; background.el); in one, heard.
       (unless (agent-workspace--background-heard agent event)
         (agent-workspace--self-turn-update agent event)))
      ('usage-update
       ;; Its model's result, where its kind's adapter names it (its
       ;; :turn-end-meta: claude-agent-acp's origin; another's turn ends
       ;; once quiet): a turn it started by itself is over.
       (when-let* (((or (eq state 'working) (agent-workspace--canvas-hand-p agent)))
                   ((gethash agent agent-workspace--self-turns))
                   (key (agent-workspace--kind-get (agent-workspace-agent-kind agent) :turn-end-meta))
                   ((alist-get key (alist-get :meta data))))
         (agent-workspace--self-turn-end agent)))
      ('permission-request
       (agent-workspace--self-turn-asked agent)
       (let ((tool-call (alist-get :tool-call data)))
         (agent-workspace--raise-hand
          agent (if-let* ((questions (agent-workspace--permission-questions agent tool-call)))
                    ;; Questions asked as a permission (Qwen Code's): a question.
                    (list :kind 'question
                          :title (if (cdr questions)
                                     (format "%d questions" (length questions))
                                   (alist-get 'question (car questions)))
                          :questions questions
                          :request-id (alist-get :request-id data))
                  (append (list :kind 'permission
                                :title (alist-get :title tool-call)
                                :tool-kind (alist-get :kind tool-call)
                                :request-id (alist-get :request-id data))
                          (when-let* ((description (agent-workspace--tool-call-description tool-call)))
                            (list :description description)))))))
      ('elicitation-request
       (agent-workspace--self-turn-asked agent)
       (agent-workspace--raise-hand
        agent (list :kind 'question :title (alist-get :message data)
                    :request-id (alist-get :request-id data))))
      ('turn-complete
       (agent-workspace--turn-over agent (equal (alist-get :stop-reason data) "cancelled")))
      ('error
       ;; Its error first: the state's hooks say it (the room's stuck line).
       (setf (agent-workspace-agent-error agent) (alist-get :message data))
       (agent-workspace--set-state agent 'stuck)
       (agent-workspace--changed agent 'state))
      ('clean-up
       (unless (agent-workspace-agent-stopping agent)
         (agent-workspace--set-state agent 'home (agent-workspace--place-ended agent)))))))

(defun agent-workspace--turn-over (agent &optional cancelled)
  "AGENT's turn is over (CANCELLED: you interrupted it):
done, or at the desk if you're looking at it or interrupted it; then
waiting, if work of it still runs in the background (background.el).
Its hand raised for a question on its canvas (a turn it started by
itself, as it asked): kept."
  ;; Its branch as its worktree is: renamed by it, once (worktree.el).
  (agent-workspace--branch-sync agent)
  (agent-workspace--once-turn-over agent cancelled)
  (agent-workspace--unfinished-turn-over agent cancelled)
  (if (and (not cancelled) (agent-workspace--canvas-hand-p agent))
      (agent-workspace--turn-ended agent)
    (agent-workspace--set-state
     agent (if (or cancelled (agent-workspace--looked-at-p agent)) 'desk 'done))
    (agent-workspace--background-turn-end agent)))

(defun agent-workspace--raise-hand (agent ask)
  "AGENT raises its hand:
ASK says what for, given a :key of its own (no other hand's, in this
session or any before: a request's id is counted per connection).  What
its hand was raised for already and still waits in its session is kept
under it (its :under), each answered by its own key."
  (let ((since (agent-workspace-agent-since agent))
        (under (and (agent-workspace--hand-still-asks-p agent) (agent-workspace-agent-ask agent))))
    (setf (agent-workspace-agent-ask agent)
          (append ask
                  (list :key (format "%x.%d" (truncate (* 1000000 (float-time)))
                                     (cl-incf agent-workspace--hand-count)))
                  (and under (list :under under))))
    (if (eq (agent-workspace-agent-state agent) 'hand)
        (agent-workspace--changed agent 'state)
      (agent-workspace--set-state agent 'hand))
    (setf (agent-workspace-agent-since agent) (or since (float-time)))
    (agent-workspace--run-hook agent-workspace--hand-handlers 'agent-workspace-hand-functions agent)))

(defun agent-workspace--looked-at-p (agent)
  "Non-nil if AGENT's session is shown, in a window of a visible frame."
  (when-let* ((buffer (agent-workspace-agent-buffer agent)))
    (and (buffer-live-p buffer)
         (seq-some (lambda (window) (frame-visible-p (window-frame window)))
                   (get-buffer-window-list buffer nil t)))))

(defun agent-workspace-seen (agent)
  "You looked at AGENT (its pane shown): done becomes at the desk.
Waiting, it's at the desk once that's over."
  (pcase (agent-workspace-agent-state agent)
    ('done (agent-workspace--set-state agent 'desk))
    ('waiting (agent-workspace--background-seen agent))))

;; ====== MAKING ONE ======

(defconst agent-workspace-coordinator-name "coordinator"
  "Who has an issue in Beads while the coordinator does its step itself.
No agent has that name: its issues would be taken for the coordinator's.")

(defun agent-workspace-name-valid-p (name)
  "Non-nil if NAME can be an agent's:
typed after # in the room, it's a lowercase letter, then lowercase
letters, digits or -, at most 20 (it names its branch and folder too).
Not `agent-workspace-coordinator-name'."
  (and (stringp name)
       (not (equal name agent-workspace-coordinator-name))
       (let ((case-fold-search nil))
         (string-match-p "\\`[a-z][a-z0-9-]\\{0,19\\}\\'" name))))

(defun agent-workspace--check-name (name project &optional except)
  "Signal a user error if NAME can't be an agent's in PROJECT's crew.

Signal a user error if NAME can't be an agent's in PROJECT's crew (but
EXCEPT's, an agent being renamed): taken by one running or one its saved
crew keeps while it doesn't run (`agent-workspace-crew-members')."
  (when (equal name agent-workspace-coordinator-name)
    (user-error "Not a name for an agent: %s is the coordinator's own" name))
  (unless (agent-workspace-name-valid-p name)
    (user-error "Not a name for an agent: %S (a lowercase letter, then lowercase letters, digits or -)" name))
  (when-let* ((other (car (seq-find (lambda (member) (string-equal-ignore-case (car member) name))
                                    (agent-workspace-crew-members project)))))
    (unless (and except (equal other (agent-workspace-agent-name except)))
      (user-error "There's an agent named %s already" other))))

(defun agent-workspace-free-colour (&optional project prefer)
  "A colour no agent of PROJECT's crew has, running or saved.

A colour no agent of PROJECT's crew has, running or saved
\(`agent-workspace-crew-saved'): PREFER (its role's) if it's free, else the
first of `agent-workspace-colours'; all in use, the one fewest have.
One too close to the theme's background to be seen (black, in many dark
themes) is passed over, PREFER too, unless they all are."
  (let* ((project (or project (agent-workspace-project)))
         (used (append (mapcar #'agent-workspace-agent-colour (agent-workspace-agents project))
                       (seq-keep (lambda (entry) (plist-get entry :colour))
                                 (and project (agent-workspace-crew-saved project)))))
         (seen (lambda (colour) (agent-workspace--stands-out-p (agent-workspace-colour-face colour))))
         (colours (or (seq-filter seen agent-workspace-colours) agent-workspace-colours)))
    (or (and prefer (not (member prefer used)) (funcall seen prefer) prefer)
        (seq-find (lambda (colour) (not (member colour used))) colours)
        (car (seq-sort-by (lambda (colour) (seq-count (lambda (c) (equal c colour)) used))
                          #'< colours)))))

(defvar agent-workspace--issue-known nil
  "What bd just said of the issue being given, while it is, or nil.
\(:id ID :issue ISSUE :events EVENTS), as `agent-workspace--issue-know' has
it: bd isn't asked again, Emacs waiting, for its labels and its flow.")

(defvar agent-workspace--start-now nil
  "Non-nil: a session starts now, bd waited for: a message goes to it next.")

(defvar agent-workspace--create-unseen nil
  "Non-nil while a request from outside the app makes agents.
The command's new and crew: you may be writing in another's pane, so the
app selects none of them (`agent-workspace--changed-h').")

(defun agent-workspace--create-check-worker (role model mode effort kind issue once)
  "A user error if a worker can't be made with what it's given.
ROLE, MODEL, MODE, EFFORT, KIND or ISSUE, or ONCE, one job: each comes
with an issue's role, or needs one."
  (when-let* ((what (cond (role "a role") (model "a model") (mode "a mode") (effort "an effort") (kind "a kind"))))
    (user-error "A worker has %s with each issue it's given, none of its own" what))
  (when issue
    (user-error "A worker is made with no issue: give it %s once it's made" issue))
  (when once
    (user-error "An agent for one job needs a role: a worker has none")))

(cl-defun agent-workspace-create (&key role name colour model mode effort prompt issue issue-title
                                       issue-type project kind once maker worker borrow then)
  "Make an agent in PROJECT's crew (default: the current project's)
and start it: ROLE (its name, required but for WORKER), NAME (required), COLOUR
\(default: its role's while free, else a free one), MODEL, MODE and
EFFORT (default: its role's), KIND (an agent of `agent-workspace-kinds';
default: its role's kind:, else `agent-workspace-kind').  It gets its
own worktree, always, and its session starts there.  PROMPT, if given,
is its first message, sent once it's ready (with ISSUE, only if it still
has it by then: killed meanwhile, it was given back); ISSUE (an id, and
ISSUE-TITLE, ISSUE-TYPE), the issue it's for (its branch for it opened
in its worktree: `agent-workspace-give'): its first message unless
PROMPT, \"Work on ID: TITLE\", claimed in bd as it first (as t does: no
looping worker takes it meanwhile).  ONCE: it's made for one job, PROMPT
\(required), by MAKER (an agent of the crew; nil: you), and leaves once
it's done (once.el).  WORKER: it's a worker, which takes the role of each
issue it's given (workers.el): made without ROLE, MODEL, MODE, EFFORT,
KIND, ISSUE and ONCE.  Return the agent.

BORROW: the worktree of yours ISSUE's branch is checked out in, which you let
it borrow (`agent-workspace--borrow-ask'): its session starts there.

THEN, a function: ISSUE is claimed, then its worktree made, in the
background, Emacs not waiting for them, the agent in the crew at once,
`waking' (see WHILE ITS WORKTREE IS MADE).  THEN is called with it and
WHY: nil once its worktree is there, just before its session starts; why
it wasn't made, the agent out of the crew again; or `left', if it left
the crew meanwhile.

A step failing says which: the issue claimed by another, or its worktree
\(or its issue's branch) not made, nothing is (the claim given back); its
session not started, it's stuck saying why, in the crew."
  (let ((project (or project (agent-workspace-project)
                     (user-error "Not in a git repository: a crew needs one"))))
    (if worker
        (agent-workspace--create-check-worker role model mode effort kind issue once)
      (unless (and (stringp role) (not (string-empty-p role)))
        (user-error "An agent needs a role")))
    (when once
      (unless (and (stringp prompt) (not (string-empty-p (string-trim prompt))))
        (user-error "An agent for one job needs its prompt: the job"))
      ;; Those a crew closed left: before one takes a name of theirs.
      (agent-workspace--once-recover project))
    (unless worker
      (agent-workspace--check-role project role))
    (agent-workspace--check-name name project)
    (when (and then (agent-workspace--making-in
                     (agent-workspace-worktree-directory (agent-workspace--root project) name)))
      (user-error "%s's worktree is being made for one that left: try again in a moment" name))
    (when (and then (agent-workspace--removing-p
                     project name
                     (agent-workspace-worktree-directory (agent-workspace--root project) name)))
      (user-error "%s's worktree is still being removed, for one that left: try again in a moment" name))
    (when-let* (((and then issue))
                (other (seq-find (lambda (other) (equal (agent-workspace--giving-id other) issue))
                                 (agent-workspace-agents project))))
      (user-error "%s not given to %s: it's being given to %s already" issue name
                  (agent-workspace-agent-name other)))
    ;; Its first agent here: not if the crew runs in another Emacs.
    (unless (agent-workspace-agents project)
      (agent-workspace--crew-lock-check project))
    (when (and colour (not (member colour agent-workspace-colours)))
      (user-error "Not a colour for an agent: %s (one of %s)"
                  colour (string-join agent-workspace-colours ", ")))
    (let ((agent (agent-workspace--make-agent
                  :name name :role role :state 'waking
                  :kind (or kind (plist-get (funcall agent-workspace-role-function project role) :kind)
                            agent-workspace-kind)
                  :kind-given (and kind t)
                  :colour (or colour (agent-workspace-free-colour
                                      project (plist-get (funcall agent-workspace-role-function project role)
                                                         :colour)))
                  :model model :mode mode :effort effort
                  :project (agent-workspace--root project))))
      (agent-workspace--worker-set agent worker)
      (when borrow
        (puthash agent borrow agent-workspace--borrows))
      (if then
          (agent-workspace--create-go agent then prompt issue issue-title issue-type once maker)
        (when-let* ((why (and issue (agent-workspace--bd-claim agent issue))))
          (user-error "%s not given to %s: %s" issue name why))
        (agent-workspace--with-git-known (agent-workspace-agent-project agent)
          (condition-case err
              (progn
                (agent-workspace-worktree-ensure agent)
                (when issue
                  (agent-workspace-issue-branch-open agent issue issue-type issue-title)))
            (error
             (when issue (agent-workspace--bd-give-back agent issue))
             ;; Made before its issue's branch failed: nothing of it left.
             (when (agent-workspace-agent-worktree agent)
               (agent-workspace--worktree-drop-go agent 'tidy))
             (user-error "%s's worktree: %s" name (error-message-string err))))
          (agent-workspace--create-join agent once maker prompt)
          (when issue
            (agent-workspace-give agent issue issue-title issue-type))
          (agent-workspace--changed agent 'created)
          ;; All of it waited for: what its flow tells it too.
          (let ((agent-workspace--start-now t))
            (agent-workspace--create-start agent prompt issue issue-title))))
      agent)))

(defun agent-workspace--create-join (agent once maker prompt)
  "AGENT, just made, in its crew.
ONCE, MAKER, PROMPT: as `agent-workspace-create' takes them."
  (let ((key (agent-workspace-agent-project agent)))
    (puthash key (append (gethash key agent-workspace--crews) (list agent)) agent-workspace--crews)
    (agent-workspace--crew-lock-take key))
  (when once
    (agent-workspace--once-register agent maker prompt)))

(defun agent-workspace--create-start (agent prompt issue title)
  "AGENT, just made, started: sent PROMPT, or its ISSUE's (its TITLE), if any."
  (agent-workspace--start-then
   agent (and (or prompt issue)
              (lambda (agent)
                (agent-workspace-send agent (or prompt (agent-workspace--issue-prompt-to agent issue title))
                                      :submit t)))
   ;; PROMPT sent in its place doesn't say its issue's flow.
   (and issue (not prompt))))

(defun agent-workspace--create-go (agent then prompt issue title type once maker)
  "AGENT, just made, in its crew at once, the rest in the background.
ISSUE claimed, its worktree made, ISSUE's branch opened there, each once
the one before is done; then THEN and its session
\(`agent-workspace--create-end').  THEN, PROMPT, ISSUE, TITLE, TYPE, ONCE and
MAKER: `agent-workspace-create''s."
  (agent-workspace--create-join agent once maker prompt)
  ;; Its handlers find it being made.
  (agent-workspace--making-put
   agent (agent-workspace-worktree-directory (agent-workspace-agent-project agent) (agent-workspace-agent-name agent)))
  (let ((end (lambda (why known)
               (agent-workspace--create-end agent why known then prompt issue title))))
    (cl-flet ((make (known-issue)
                (agent-workspace--worktree-make
                 agent
                 (lambda (why known)
                   (if (or why (not issue)
                           ;; Killed, or out of its crew, since: given back.
                           (not (equal (agent-workspace-agent-issue agent) issue)))
                       (funcall end (and why (agent-workspace--create-why agent why)) known)
                     (let ((agent-workspace--issue-known known-issue))
                       (agent-workspace--issue-branch-then
                        agent issue type title
                        (lambda (why _)
                          (let ((agent-workspace--issue-known known-issue))
                            (funcall end (and why (agent-workspace--create-why agent why)) known)))
                        :known known)))))))
      (if (not issue)
          (make nil)
        (agent-workspace--giving-put agent issue)
        (agent-workspace--create-claim
         agent issue
         (lambda (why known)
           (cond ((stringp why) (funcall end why nil))
                 ((not (memq agent (agent-workspace-agents (agent-workspace-agent-project agent))))
                  (funcall end nil nil))
                 (t (unless why
                      (agent-workspace--note-issue agent issue title))
                    (make known))))))))
  (agent-workspace--changed agent 'created))

(defun agent-workspace--create-why (agent why)
  "Why AGENT wasn't made, its worktree or its branch there failing with WHY."
  (format-message "%s's worktree: %s" (agent-workspace-agent-name agent) why))

(defun agent-workspace--create-claim (agent issue then)
  "ISSUE claimed for AGENT, just made, in the background.
THEN called with WHY and what bd said of it (`agent-workspace--issue-known').
WHY: nil once claimed; why it wasn't, in words; or `gone': given back,
AGENT killed, asleep or out of its crew meanwhile."
  (cl-flet ((wanted ()
              (and (equal (agent-workspace--giving-id agent) issue)
                   (eq (agent-workspace-agent-state agent) 'waking)
                   (memq agent (agent-workspace-agents (agent-workspace-agent-project agent)))))
            (gone ()
              (agent-workspace--giving-put agent nil)
              (agent-workspace--bd-give-back agent issue)
              (funcall then 'gone nil)))
    (agent-workspace-coordinator-claim-for
     agent issue
     (lambda (why said)
       (cond (why
              (agent-workspace--giving-put agent nil)
              (funcall then (format-message "%s not given to %s: %s" issue (agent-workspace-agent-name agent) why)
                       nil))
             ((not (wanted)) (gone))
             (t (agent-workspace--issue-know
                 agent issue said
                 (lambda (known)
                   (if (not (wanted))
                       (gone)
                     (agent-workspace--giving-put agent nil)
                     (funcall then nil known))))))))))

(defun agent-workspace--made-p (agent)
  "AGENT's worktree no longer being made: non-nil if AGENT is in its crew still.
Forgotten meanwhile: what its worktree becomes, done now
\(`agent-workspace--worktree-drop-go').  Its crew closed: its worktree kept, for
when it opens again."
  (let ((making (gethash agent agent-workspace--making)))
    (agent-workspace--making-put agent nil)
    (or (and (memq agent (agent-workspace-agents (agent-workspace-agent-project agent))) t)
        (when (plist-get making :forget)
          (agent-workspace--worktree-drop-go agent (plist-get making :forget) (plist-get making :shown)
                                             (plist-get making :then))
          nil))))

(defun agent-workspace--create-end (agent why known then prompt issue title)
  "AGENT's worktree made in the background, or not, WHY: it goes on.
KNOWN: what git said of its project.  THEN, PROMPT, ISSUE and TITLE:
`agent-workspace-create''s.  Not made: out of the crew.  Asleep or gone
home since: no session.  Killed, then woken: its session without ISSUE,
given back, nor PROMPT, which was for it.  Forgotten: its worktree gone too
\(`agent-workspace--made-p')."
  (let ((agent-workspace--git-known known)
        (in-crew (agent-workspace--made-p agent)))
    (cond
     ((not in-crew) (funcall then agent 'left))
     (why
      (when (agent-workspace-agent-worktree agent)
        (agent-workspace--worktree-drop-go agent 'tidy))
      (agent-workspace--create-undo agent)
      (funcall then agent why))
     (t
      (when issue
        (agent-workspace--issue-branch-undo agent issue))
      (funcall then agent nil)
      (when (eq (agent-workspace-agent-state agent) 'waking)
        (if (equal (agent-workspace-agent-issue agent) issue)
            (agent-workspace--create-start agent prompt issue title)
          (agent-workspace--create-start agent nil nil nil)))))))

(defun agent-workspace--create-undo (agent)
  "AGENT, its worktree not made, out of its crew again, its issue given back."
  (agent-workspace--give-back agent)
  (agent-workspace--leave-crew agent)
  ;; Not gone home, which would be said: it never came.
  (setf (agent-workspace-agent-state agent) 'home)
  (agent-workspace--changed agent 'forgotten))

(defun agent-workspace--worktree-drop-go (agent how &optional shown then)
  "AGENT, out of its crew, its worktrees gone as HOW says, in the background.
HOW: as `agent-workspace-forget' has it.  `remove' was said before: holding
more than SHOWN, what its worktree was known to hold then, it's kept, and
said (`agent-workspace--once-kept').  Failing, said, never signalled: nobody
waits for it.  THEN: as `agent-workspace-forget' calls it."
  (let* ((project (agent-workspace-agent-project agent))
         (known (list :project (file-name-as-directory project))))
    (puthash agent (or (agent-workspace-agent-worktree agent) t) agent-workspace--removing)
    (agent-workspace--worktrees-go
     (agent-workspace--worktree-leave-steps agent how shown) project
     (lambda (why result)
       (remhash agent agent-workspace--removing)
       (let ((why (or why (plist-get result :why)))
             (holds (plist-get result :holds)))
         (cond (why (agent-workspace--branch-say
                     agent (format "left, but its %s still there: %s"
                                   (if (agent-workspace--worktree-live agent) "worktree is" "branches are") why)))
               (holds
                (let ((agent-workspace--git-known known))
                  (agent-workspace--once-kept agent (agent-workspace--once-work-text project holds)))))
         (when then
           (funcall then agent why (plist-get result :stay)))))
     known)))

(defvar agent-workspace--issue-prompt-follows nil
  "Non-nil while a session starts that's sent its issue's prompt next.
That says where the issue is in its flow, so what the agent's told as it
starts doesn't (`agent-workspace--flow-context').")

(defvar agent-workspace--starts-put-off :no
  "While a crew's agents are made together (`agent-workspace--together'):
the sessions' starts put off, the last first ((AGENT THEN FOLLOWS)...);
else :no.")

(defvar agent-workspace--starting-then nil
  "While an agent's session starts: (AGENT . THEN), or nil.
THEN, called with it once it started, though its start is cut short and
tried again, or another start takes its place (`agent-workspace--start-wait',
`agent-workspace--start-hold').")

(defun agent-workspace--starting-then-of (agent)
  "What's called with AGENT once the start going on has started it, or nil."
  (and (eq (car agent-workspace--starting-then) agent)
       (cdr agent-workspace--starting-then)))

(defun agent-workspace--once-only (function)
  "FUNCTION, called the first time only, though several starts are given it."
  (let ((called nil))
    (lambda (&rest args)
      (unless called
        (setq called t)
        (apply function args)))))

(defun agent-workspace--start-then (agent then &optional follows)
  "AGENT's session started, then THEN (a function of AGENT, or nil)
called if it did.  FOLLOWS: THEN sends its issue's prompt
\(`agent-workspace--issue-prompt-follows').  Put off while a crew's agents
are made together
\(`agent-workspace--together').  Its session's buffer, if it started now."
  (if (listp agent-workspace--starts-put-off)
      (push (list agent then follows) agent-workspace--starts-put-off)
    (let* ((then (and then (agent-workspace--once-only then)))
           (started (let ((agent-workspace--issue-prompt-follows follows)
                          (agent-workspace--starting-then (and then (cons agent then))))
                      (agent-workspace--start agent))))
      ;; Not started yet, bd asked first, say: kept with its start till then.
      (when (and then started)
        (funcall then agent))
      started)))

(defun agent-workspace--together (function)
  "Call FUNCTION, the agents it makes or starts again in a crew.

Call FUNCTION, the agents it makes or starts again in a crew (a crew
made at once, crew.json's) started only once it returns, in order: each
session's context worked out with the whole crew there (its roster, whom
it hands to), and what FUNCTION sets (crew.json's talk switch) set.
Return FUNCTION's value."
  (let (value starts)
    (let ((agent-workspace--starts-put-off nil))
      (setq value (funcall function)
            starts (reverse agent-workspace--starts-put-off)))
    (pcase-dolist (`(,agent ,then ,follows) starts)
      ;; Still in its crew, still to start.
      (when (and (memq agent (agent-workspace-agents (agent-workspace-agent-project agent)))
                 (eq (agent-workspace-agent-state agent) 'waking))
        (agent-workspace--start-then agent then follows)))
    value))

(defun agent-workspace-issue-prompt (issue &optional title)
  "Your message giving an agent ISSUE (with its TITLE)."
  (if title (format "Work on %s: %s" issue title) (format "Work on %s" issue)))

(declare-function agent-workspace--flow-prompt "agent-workspace-flow-prompt")
(declare-function agent-workspace--repositories-prompt "agent-workspace-worktree-repositories")

(defun agent-workspace--issue-prompt-to (agent issue &optional title)
  "Your message giving AGENT ISSUE (with its TITLE).
`agent-workspace-issue-prompt''s, then where its worktrees of other
repositories are, if it gets any (worktree-repositories.el): \"Work on proj-a1b:
Lexer\\n\\nIts changes to other repositories go in your worktrees of
them...\"; then, if it's in a flow, its step there and where each outcome
leads (flow-prompt.el)."
  (concat (agent-workspace-issue-prompt issue title)
          (agent-workspace--repositories-prompt agent issue)
          (agent-workspace--flow-prompt agent issue)))

;; ====== WHAT YOU DO TO ONE ======

(defun agent-workspace--live-or-error (agent)
  "AGENT's session buffer, or a user error saying it doesn't run."
  (or (and (agent-workspace-live-p agent) (agent-workspace-agent-buffer agent))
      (user-error "%s is %s" (agent-workspace-agent-name agent) (agent-workspace-state-text agent))))

(defun agent-workspace-interrupt (agent)
  "Interrupt AGENT's turn (its raised hands refused)."
  (with-current-buffer (agent-workspace--live-or-error agent)
    (agent-shell-interrupt t)))

(defun agent-workspace-kill (agent)
  "End AGENT's session: it's gone home, its worktree kept.
The issue you gave it, if still in progress and assigned to it, goes
back: open, unassigned."
  (agent-workspace--stop agent 'home)
  (agent-workspace--give-back agent))

(defvar agent-workspace--restart-why nil
  "Why the agent whose session starts again does, while it starts: \"10m idle\".")

(defun agent-workspace-restart (agent &optional why then)
  "Start AGENT again, with a fresh session;
not running (asleep, gone home), only if its role has room for one more,
as when it's woken.  WHY, said with it in the room: \"10m idle\" (ada
started again, fresh: 10m idle).  Its session's buffer, or nil if it
didn't start: AGENT stuck, saying why; or `waking', bd asked first, in the
background, where the issue it holds is in its flow, or its place on another
machine prepared (its role's runs-on).  THEN, a function, is
called with AGENT once its session started, now or then; started again
with another before that, that one alone is, once.  Without one, THEN still."
  (unless (agent-workspace-live-p agent)
    (agent-workspace--check-room (agent-workspace-agent-project agent) (agent-workspace-agent-role agent)))
  ;; Asked for: as many tries as a first start.
  (agent-workspace--start-tries-forget agent)
  (let ((agent-workspace--restart-why why))
    (agent-workspace--start-then agent then agent-workspace--issue-prompt-follows)))

(defun agent-workspace-sleep (agent)
  "Put AGENT to sleep: its session stopped, it stays in the crew."
  (agent-workspace--stop agent 'asleep))

(defun agent-workspace-wake (agent &optional then)
  "Wake AGENT (asleep or gone home, or stuck): a fresh session.
THEN, and what's returned: as `agent-workspace-restart' has them."
  (when (and (agent-workspace-live-p agent)
             (not (eq (agent-workspace-agent-state agent) 'stuck)))
    (user-error "%s is awake" (agent-workspace-agent-name agent)))
  (agent-workspace-restart agent nil then))

(defun agent-workspace-forget (agent &optional worktree then)
  "Take AGENT out of its crew, its session stopped first.
Its worktree and branches: WORKTREE (`keep', `remove', or `tidy': the
worktree removed, the branches with work the main one hasn't kept), or if
nil, removed when they hold nothing the main checkout hasn't, else you're
shown what they hold and asked: no work is lost without asking.  Its
worktree still being made: gone once it's there, but kept, and said, if
it then holds work that wasn't known (one it had before, moved).

THEN, a function: git removes them in the background, Emacs not waiting
for it, AGENT out of the crew at once (see WHILE ITS WORKTREE IS REMOVED).
Work found then that you weren't shown is kept with its worktree, and
said, whatever WORKTREE says; so is a failure.  THEN is called once that's
over, with AGENT, WHY (what failed, or nil) and
the branches that `tidy' kept, in words.

The issue you gave it goes back, as when it's killed
\(`agent-workspace--give-back')."
  (let* ((making (gethash agent agent-workspace--making))
         (_ (unless making (agent-workspace--opening-wait agent)))
         (shown (and (or making then) (not worktree) (agent-workspace-worktree-work agent)))
         (how (agent-workspace-worktree-fate agent worktree shown))
         ;; Made while you were asked: no longer being made.
         (made (not (agent-workspace--making-p agent)))
         (go (and made (or making then)))
         (left nil))
    ;; Before its issue goes back: its worktrees of other repositories are
    ;; removed with it.
    (when go
      (puthash agent t agent-workspace--removing))
    (unwind-protect
        (progn
          (agent-workspace--stop agent 'home)
          (agent-workspace--give-back agent)
          (agent-workspace--leave-crew agent)
          (setq left t))
      (unless left
        (remhash agent agent-workspace--removing)))
    ;; Out of the crew, said so whatever its worktree's removal does (its
    ;; bar, crew.json): that failing is said after.
    (unwind-protect
        (cond (go (agent-workspace--worktree-drop-go agent how shown then))
              (made (agent-workspace--worktree-drop agent how))
              (t (plist-put making :forget how)
                 (plist-put making :shown shown)
                 (plist-put making :then then)))
      (agent-workspace--changed agent 'forgotten))))

(defun agent-workspace--leave-crew (agent)
  "AGENT taken out of its crew, and the crew's lock released if it was the last."
  (let ((key (agent-workspace-agent-project agent)))
    (puthash key (remq agent (gethash key agent-workspace--crews)) agent-workspace--crews)
    (unless (gethash key agent-workspace--crews)
      (remhash key agent-workspace--crews)
      (agent-workspace--crew-lock-release key))))

(defun agent-workspace--worktree-drop (agent how)
  "AGENT's worktree and branches gone, or kept, as HOW says.
HOW: `keep', `remove' or `tidy' (`agent-workspace-forget')."
  ;; What git said as it was made: not so once it's removed.
  (let ((agent-workspace--git-known nil))
    (pcase how
      ('remove (agent-workspace-worktree-remove agent))
      ('tidy (agent-workspace--worktree-tidy agent)))))

(defun agent-workspace-recolour (agent colour)
  "Give AGENT COLOUR, one of `agent-workspace-colours'."
  (unless (member colour agent-workspace-colours)
    (user-error "Not a colour for an agent: %s" colour))
  (setf (agent-workspace-agent-colour agent) colour)
  (agent-workspace--changed agent 'colour))

(defun agent-workspace-rename (agent name)
  "Rename AGENT to NAME: its session, its worktree and its branch too.
Not while it works, nor to a name a forgotten agent left (its worktree
or branch still there); a running session starts again, fresh (its
worktree moved)."
  (let ((project (agent-workspace-agent-project agent)))
    (agent-workspace--check-name name project agent)
    (when (memq (agent-workspace-agent-state agent) '(working hand))
      (user-error "%s is working: rename it once it's done" (agent-workspace-agent-name agent)))
    ;; Its claim is being made in bd in the name it has.
    (when-let* ((id (agent-workspace--giving-id agent)))
      (user-error "%s is being given %s: rename it in a moment" (agent-workspace-agent-name agent) id))
    (when (and (not (equal name (agent-workspace-agent-name agent)))
               (agent-workspace--name-left-p project name))
      (user-error "%s is the name of a forgotten agent: its worktree or branch is still there" name))
    (agent-workspace--move agent name)))

(defun agent-workspace-set-role (agent role)
  "Give AGENT ROLE: its worktrees, their branches and locks stay as they are.
Not while it works; a running session starts again, fresh, as ROLE says.
Not a worker: its role comes with its issue."
  (when (agent-workspace-worker-p agent)
    (user-error "%s is a worker: its role comes with its issue" (agent-workspace-agent-name agent)))
  (unless (equal role (agent-workspace-agent-role agent))
    (agent-workspace--check-changes agent "role")
    (agent-workspace--change-stopped
     agent 'role (lambda ()
                   (setf (agent-workspace-agent-role agent) role)
                   ;; Its new role's kind, unless one was given it.
                   (agent-workspace--follow-role-kind agent)))))

(defun agent-workspace-set-kind (agent kind model)
  "Make AGENT one of KIND, a key of `agent-workspace-kinds', on MODEL.
KIND is given it: kept, whatever its role's.  Its own mode and effort, the
old kind's, are dropped; its worktrees, their branches and locks stay as
they are.  Not while it works; a running session starts again, fresh.
Not a worker: its kind comes with its issue."
  (when (agent-workspace-worker-p agent)
    (user-error "%s is a worker: its kind comes with its issue" (agent-workspace-agent-name agent)))
  (unless (assq kind agent-workspace-kinds)
    (user-error "No such kind of agent: %s" kind))
  (agent-workspace--check-changes agent "kind")
  (agent-workspace--change-stopped
   agent 'settings (lambda ()
                     (agent-workspace--kind-set agent kind model)
                     (setf (agent-workspace-agent-kind-given agent) t))))

(defun agent-workspace--change-stopped (agent what change)
  "Call CHANGE, which changes AGENT's WHAT, its session stopped meanwhile.
WHAT is said (`agent-workspace-change-functions'), then the session, if
one ran, starts again, fresh."
  (let ((live (agent-workspace-live-p agent)))
    (when live (agent-workspace--stop agent 'waking))
    (funcall change)
    (agent-workspace--changed agent what)
    (when live (agent-workspace--start agent))))

(defun agent-workspace--check-changes (agent what)
  "A user error if AGENT's WHAT, \"role\" say, can't change now.
It works, or its worktree is being made, or changing branch."
  (when (memq (agent-workspace-agent-state agent) '(working hand))
    (user-error "%s is working: change its %s once it's done" (agent-workspace-agent-name agent) what))
  (agent-workspace--check-worktree-still agent))

(defun agent-workspace--check-worktree-still (agent)
  "A user error if AGENT's worktree is being made, or changing branch."
  (when (agent-workspace--making-p agent)
    (user-error "%s's worktree is being made: try again in a moment" (agent-workspace-agent-name agent)))
  (when (agent-workspace--opening-p agent)
    (user-error "%s's worktree is changing branch: try again in a moment" (agent-workspace-agent-name agent))))

(defun agent-workspace--move (agent name)
  "AGENT renamed NAME:
its worktree moved after it, its session stopped meanwhile and started
again.  Refused before anything changes if its worktree can't move
\(`agent-workspace-worktree-move-blocker'); failing midway, AGENT as it
was (its name, its worktree, locked, its branch; its session started
again, what was open there opened again: changed `unmoved'), a user
error saying why."
  (agent-workspace--check-worktree-still agent)
  (when-let* ((why (agent-workspace-worktree-move-blocker agent name)))
    (user-error "%s" why))
  (let ((live (agent-workspace-live-p agent))
        (state (agent-workspace-agent-state agent))
        (was (agent-workspace-agent-name agent)))
    (when live (agent-workspace--stop agent 'waking))
    (agent-workspace--run-hook agent-workspace--moving-handlers 'agent-workspace-moving-functions agent)
    (let ((failed (condition-case err
                      (progn (agent-workspace-worktree-move agent name) nil)
                    (error (error-message-string err)))))
      (when (and (not failed) (not (equal was name)))
        (agent-workspace--run-hook agent-workspace--renamed-handlers 'agent-workspace-renamed-functions agent was))
      (agent-workspace--changed agent (if failed 'unmoved 'renamed))
      (if live
          (agent-workspace--start agent)
        (agent-workspace--set-state agent state))
      (when failed
        (user-error "%s %s: %s" was "isn't renamed" failed)))))

(defun agent-workspace-give (agent issue &optional title type)
  "Give AGENT ISSUE (its TITLE, its TYPE: bd's issue_type)
to work on, before its prompt is sent (t, the room's offer, the coordinator,
:issue as it's made all come here): its branch for it opened in its
worktree first (worktree.el: TYPE/ID-SLUG, from the main checkout's
branch; as its next turn starts if it's working), a user error if it
can't be (changes not committed there): nothing given.  Then noted: what
its state says.  nil: none, its branch as it is."
  (when issue
    (agent-workspace-issue-branch-open agent issue type title))
  (agent-workspace--note-issue agent issue title))

(defvar agent-workspace--issue-noted (make-hash-table :test #'eq :weakness 'key)
  "When each agent's issue was noted, a `float-time':
a fetch of the issues started before it may not have its claim yet.")

(defun agent-workspace--note-issue (agent issue &optional title)
  "Note that AGENT works on ISSUE (its TITLE): what its state says.  nil:
none.  Its branch as it is (an issue it claimed itself:
coordinator-dispatch.el).  The one it had, if it left it with changes not
committed, waits for it (`agent-workspace--issue-left').  A worker has ISSUE's
role from then on, none with none.  A worktree of yours borrowed for the one
it had is handed back."
  (let ((had (agent-workspace-agent-issue agent))
        (role (agent-workspace-agent-role agent)))
    (when (agent-workspace-worker-p agent)
      (setf (agent-workspace-agent-role agent) (and issue (agent-workspace--worker-role-noted agent issue)))
      (remhash agent agent-workspace--worker-taking))
    (setf (agent-workspace-agent-issue agent) issue
          (agent-workspace-agent-issue-title agent) (and issue title))
    (puthash agent (float-time) agent-workspace--issue-noted)
    (agent-workspace--changed agent 'issue)
    (unless (equal role (agent-workspace-agent-role agent))
      (agent-workspace--changed agent 'role))
    (agent-workspace--borrow-noted agent issue)
    (unless (equal had issue)
      (agent-workspace--issue-left agent had))))

(defun agent-workspace--give-back (agent)
  "The issue AGENT had, if it's still in progress and assigned to AGENT:
open again, unassigned (bd as AGENT, in the background; a failure said in
its room: `agent-workspace--bd-give-back').  AGENT then has none.  One
being claimed for AGENT as it's made: given back once it is
\(`agent-workspace--create-claim')."
  (when (agent-workspace--making-p agent)
    (agent-workspace--giving-put agent nil))
  (when-let* ((issue (agent-workspace-agent-issue agent)))
    (agent-workspace--bd-give-back agent issue)
    (agent-workspace--note-issue agent nil)))

(defun agent-workspace-close (&optional project)
  "Close PROJECT's crew (default: the current project's) at once:
every agent exits, without asking, even one working or with its hand
raised; no process of theirs is left (session.el).  Their worktrees and
branches stay.  The crew is then gone from Emacs (started again from
what's saved).  Return their processes, (PID . START) each."
  (when-let* ((project (or project (agent-workspace-project)))
              (key (agent-workspace--root project))
              (agents (gethash key agent-workspace--crews)))
    (agent-workspace--run-hook agent-workspace--closing-handlers 'agent-workspace-closing-functions key)
    (remhash key agent-workspace--crews)
    (agent-workspace--crew-lock-release key)
    (let ((table (and (seq-some #'agent-workspace-live-p agents)
                      (agent-workspace--process-table))))
      (mapcan (lambda (agent)
                (prog1 (agent-workspace--stop agent 'home table)
                  (agent-workspace--changed agent 'closed)))
              agents))))

(defun agent-workspace-close-all ()
  "Close every crew (as Emacs quits: session.el).  Return their processes."
  (mapcan #'agent-workspace-close (agent-workspace-crews)))

(provide 'agent-workspace-core)

;;; agent-workspace-core.el ends here
