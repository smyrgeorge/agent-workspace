;;; agent-workspace-app.el --- The app: a crew's own workspace, its issues and stage  -*- lexical-binding: t; -*-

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

;; The app: a crew's own workspace, its issues on the left, its stage beside
;; them, a workspace of persp-mode's where it's on, else a window
;; configuration kept.
;;
;; Opening it (`agent-workspace-open') from inside a project switches to its
;; workspace, "crew · PROJECT" (made the first time); a project that can have
;; no crew says why (`agent-workspace-no-crew-function' offers git init); a
;; crew with no agent opens empty, c making its first (`agent-workspace-new'),
;; nothing asked.  Leaving it
;; (`agent-workspace-leave', q) goes back to the workspace you came from,
;; however you came (Doom's workspace keys too), or another there: the
;; crew goes on, its lanes under treemacs (app-sidebar.el), what needs you in
;; the mode line (a click comes back).  Closing it (`agent-workspace-quit',
;; Q, or its workspace killed however) closes the crew at once
;; (core.el): every agent exits; then the app's windows, buffers and
;; workspace go.
;;
;; One timer ticks the turns' times, and only while an app is shown.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(declare-function agent-workspace--hold-shown "agent-workspace-holds")
(declare-function agent-workspace--hold-since "agent-workspace-holds")
(declare-function agent-workspace--look-until "agent-workspace-holds")
(declare-function agent-workspace--pause-mark "agent-workspace-pause")
(declare-function agent-workspace-coordinator-remove "agent-workspace-coordinator-agents")
(declare-function agent-workspace-crew-pause-state "agent-workspace-pause")
(declare-function agent-workspace--pause-hover "agent-workspace-pause")

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-ui-canvas-shows-p "agent-ui-canvas")
(declare-function agent-workspace--bar-buffer "agent-workspace-app-stage")
(declare-function agent-workspace--bar-draw "agent-workspace-app-stage")
(declare-function agent-workspace--bars-fit "agent-workspace-app-stage")
(declare-function agent-workspace--canvas "agent-workspace-app-stage")
(declare-function agent-workspace--canvas-agent "agent-workspace-app-stage")
(declare-function agent-workspace--full-p "agent-workspace-app-stage")
(declare-function agent-workspace--headers-stale "agent-workspace-app-stage")
(declare-function agent-workspace--hint-buffer "agent-workspace-app-stage")
(declare-function agent-workspace--hint-draw "agent-workspace-app-stage")
(declare-function agent-workspace--pane-places "agent-workspace-app-stage")
(defvar agent-workspace--pane-places)
(declare-function agent-workspace--percent-escaped "agent-workspace-app-look")
(declare-function agent-workspace--read-mode "agent-workspace-new")
(declare-function agent-workspace--read-model "agent-workspace-new")
(declare-function agent-workspace--stack "agent-workspace-app-stage")
(declare-function agent-workspace--views-bare "agent-workspace-app-stage")
(declare-function agent-workspace--views-window "agent-workspace-app-stage")
(declare-function agent-workspace--views-windows "agent-workspace-app-stage")
(declare-function agent-workspace-agent-tabs "agent-workspace-app-stage")
(declare-function agent-workspace-merge "agent-workspace-worktree")
(declare-function agent-workspace-no-crew-reason "agent-workspace-worktree")
(declare-function agent-workspace-read-branch "agent-workspace-worktree")
(declare-function agent-workspace-read-role "agent-workspace-new")
(declare-function agent-workspace-once-maker-name "agent-workspace-once")
(declare-function agent-workspace-scaled-p "agent-workspace-scaling")
(declare-function agent-workspace-review "agent-workspace-worktree")
(declare-function agent-workspace-roles "agent-workspace-roles")
(declare-function agent-workspace-tally "agent-workspace-app-look")
(defvar agent-workspace--bar-of)
(defvar agent-workspace--roles-checked)

(declare-function persp-frame-switch "ext:persp-mode")
(declare-function project-root "project")
(declare-function persp-add-new "ext:persp-mode")
(declare-function persp-kill "ext:persp-mode")
(declare-function +workspace-kill "ext:workspaces")
(declare-function persp-add-buffer "ext:persp-mode")
(declare-function persp-get-by-name "ext:persp-mode")
(declare-function get-current-persp "ext:persp-mode")
(declare-function safe-persp-name "ext:persp-mode")
(declare-function persp-names "ext:persp-mode")
(declare-function doom-fallback-buffer "ext:doom-lib")
(declare-function agent-workspace--go-to-hand "agent-workspace-hands")
(declare-function agent-workspace--issues-buffer "agent-workspace-issues")
(declare-function agent-workspace--issues-redraw "agent-workspace-issues")
(declare-function agent-workspace--issues-refresh "agent-workspace-issues")
(declare-function agent-workspace--issues-goto-agent "agent-workspace-issues")
(declare-function agent-workspace--issues-agent-at "agent-workspace-issues")
(declare-function agent-workspace--branches-place "agent-workspace-worktree-branches")
(declare-function agent-workspace--reader-place "agent-workspace-issues-reader")
(declare-function agent-workspace--reader-below-place "agent-workspace-issues-reader")
(declare-function agent-workspace--reader-holder-update "agent-workspace-issues-reader")
(declare-function agent-workspace--branches-agent-at "agent-workspace-worktree-branches")
(declare-function agent-workspace--pulse-open "agent-workspace-pulse")
(declare-function agent-workspace--pulse-redraw "agent-workspace-pulse")
(declare-function agent-workspace--pulse-toggle "agent-workspace-pulse")
(declare-function agent-workspace--flow-pane-open "agent-workspace-flow-pane")
(declare-function agent-workspace--flow-pane-redraw "agent-workspace-flow-pane")
(declare-function agent-workspace--flow-pane-toggle "agent-workspace-flow-pane")
(declare-function agent-workspace-flow-problems "agent-workspace-flows")
(declare-function agent-workspace-flows "agent-workspace-flows")
(declare-function agent-workspace--scaling-on-p "agent-workspace-scaling")
(declare-function agent-workspace--monitors-open "agent-workspace-monitors-pane")
(declare-function agent-workspace--monitors-redraw "agent-workspace-monitors-pane")
(declare-function agent-workspace--monitors-toggle "agent-workspace-monitors-pane")
(declare-function agent-workspace--monitors-any-p "agent-workspace-monitors-pane")
(declare-function agent-workspace--activity-pane-open "agent-workspace-room-pane")
(declare-function agent-workspace--activity-pane-redraw "agent-workspace-room-pane")
(declare-function agent-workspace--activity-pane-toggle "agent-workspace-room-pane")
(declare-function agent-workspace-activity-pane-full "agent-workspace-room-pane")
(declare-function agent-workspace--stage-ordered "agent-workspace-favourites")
(defvar agent-workspace-pulse)
(declare-function agent-workspace--extra-open "agent-workspace-extra-pane")
(declare-function agent-workspace--extra-redraw "agent-workspace-extra-pane")
(declare-function agent-workspace--extra-sync "agent-workspace-extra-pane")
(declare-function agent-workspace--extra-toggle "agent-workspace-extra-pane")
(defvar agent-workspace-monitors-bar)
(defvar persp-mode)
(defvar *persp-hash*)
(defvar persp-nil-name)
(defvar +workspaces-main)

;; ====== VARIABLES ======

(defcustom agent-workspace-issues-width 50
  "The issue list's least width, in columns.

The issue list's least width, in columns: wider in a wide frame (see
`agent-workspace-issues-share'), less in one under 110 columns (24 at
least: the stage keeps 60 for an agent's pane)."
  :type 'natnum
  :group 'agent-workspace)

(defcustom agent-workspace-issues-share 0.4
  "The issue list's share of its frame's width, a fraction, or nil.

The issue list's share of its frame's width, a fraction: 0.4, 74 columns
in a frame 186 wide.  Never less than `agent-workspace-issues-width' (50
in a frame under about 125 columns), nor so wide that the stage keeps
fewer than 60 (40 in one of 100).  nil: `agent-workspace-issues-width'
whatever the frame."
  :type '(choice (const :tag "Its least width" nil)
                 (number :tag "A share"))
  :group 'agent-workspace)

(defun agent-workspace--issues-width-now (frame)
  "The issue list's width in FRAME, in columns.

The issue list's width in FRAME, in columns: `agent-workspace-issues-share'
of its width, `agent-workspace-issues-width' at least, less if the stage
would keep fewer than 60 columns (a terminal's 80), 24 at least.  A frame
186 wide: 74; 140 wide: 56; 100 wide: 40; 80 wide: 24."
  (let ((columns (window-total-width (frame-root-window frame))))
    (min (max agent-workspace-issues-width
              (if agent-workspace-issues-share (round (* agent-workspace-issues-share columns)) 0))
         (max 24 (- columns 60)))))

(defvar agent-workspace-no-crew-function nil
  "Called with a folder whose project can have no crew, and why (a sentence):
offer what would make one (git init).  nil: just say why.")

(defvar agent-workspace-open-functions nil
  "Called with a project as its app opens anew, until one returns non-nil:
start the project's saved crew again, what of it isn't running.")

(defvar agent-workspace-layout-functions nil
  "Called with a project when its app's layout changes:
an agent selected, a pane opened or folded.")

(defvar agent-workspace-open-issue-function nil
  "Called with an issue's id and its project's folder to show the issue:
the agent's, I.  nil: its id and title in the echo area.  RET in the
issue list reads one below it (`agent-workspace-issue-open').")

(defvar agent-workspace-line-map
  (let ((map (make-sparse-keymap)))
    (define-key map [header-line mouse-1] #'agent-workspace-line-click)
    (define-key map [mouse-1] #'agent-workspace-line-click)
    (define-key map [header-line mouse-3] #'agent-workspace-line-menu)
    (define-key map [mouse-3] #'agent-workspace-line-menu)
    map)
  "Keys on an agent's line (a bar, a header line): a click selects it.")

(cl-defstruct (agent-workspace--app (:constructor agent-workspace--make-app) (:copier nil))
  "A crew's app."
  project            ; the crew's project
  selected           ; the selected agent
  open               ; the agent whose pane is open, or nil: every pane folded
  (view 'stage)      ; the stage, the Activity panel full size (V), the branches (b) or an issue (RET, o) in the stage's place
  last               ; the agent selected before the selected one: M-` goes back to it
  own                ; its own buffers: the issue list, the bars, the hint
  windows            ; the stage's windows, as last laid out
  frame              ; the frame it's laid out in
  plan               ; what decided its layout
  sizes              ; its frame's windows' sizes, as laid out
  others             ; its frame's windows that aren't its own (a popup...), as last seen
  resizes            ; when it was last laid out after a resize
  relayout           ; its layout to come after a resize (a timer), moved at each change
  full               ; the agent whose open pane shows its Agent UI full size, or nil
  workspace)         ; its workspace's name, chosen as it's made (`agent-workspace-workspace-name')

(defvar agent-workspace--apps (make-hash-table :test #'equal)
  "The apps open: a project to its app.")

(defvar agent-workspace--timer nil
  "The timer ticking turns' times, while an app is shown.")

(defvar agent-workspace--closing nil
  "Non-nil while an app closes (its workspace killed by it).")

(defvar agent-workspace--pulse-opened (make-hash-table :test #'eq :weakness 'key)
  "The apps whose pulse's pane is open on the stage (pulse.el): an app to t.
Its agents' panes all folded then.  Kept out of the app's struct: an app
made before a reload has its slots as they were.")

(defvar-local agent-workspace--pulse-of nil
  "In the pulse's bar and its pane (pulse.el): its project's root.")

(defvar agent-workspace--flow-pane-opened (make-hash-table :test #'eq :weakness 'key)
  "The apps whose flow's pane is open on the stage: an app to t.
See flow-pane.el.  Every other pane folded then.")

(defvar-local agent-workspace--flow-pane-of nil
  "In the flow's bar and its pane (flow-pane.el): its project's root.")

(defvar agent-workspace--monitors-opened (make-hash-table :test #'eq :weakness 'key)
  "The apps whose monitors' pane is open on the stage: an app to t.
See monitors-pane.el.  Its agents' panes all folded then, the pulse's too.")

(defvar-local agent-workspace--monitors-of nil
  "In the monitors' bar and their pane (monitors-pane.el): its project's root.")

(defvar agent-workspace--extra-opened (make-hash-table :test #'eq :weakness 'key)
  "The apps with an extension's pane open on the stage: an app to its name.
See extra-pane.el.  Every other pane folded then.")

(defvar-local agent-workspace--extra-of nil
  "In an extension's pane and its bar (extra-pane.el): its project's root.")

(defvar-local agent-workspace--extra-name nil
  "In an extension's pane and its bar: its name (`agent-workspace-pane-add').")

(defvar agent-workspace--activity-pane-opened (make-hash-table :test #'eq :weakness 'key)
  "The apps whose Activity panel is open on the stage: an app to t.
See room-pane.el.  Every other pane folded then.  Full size too.")

(defvar-local agent-workspace--activity-pane-of nil
  "In the Activity panel's bar (room-pane.el): its project's root.")

(defvar agent-workspace--activity-pane-shown t
  "Non-nil: a crew's app has its Activity panel on its stage, its bar last.
Nil: none there, the panel shown full size where it's opened (#, E).
The tests of the stage's layouts turn it off, the agents' bars alone.")

;; ====== ITS STATE ======

(defun agent-workspace-frame-p (&optional frame)
  "Non-nil if FRAME (the selected one) shows a crew's app:
laid out by it: a window manager of yours can leave it alone."
  (and (frame-parameter frame 'agent-workspace) t))

(defun agent-workspace--app (project)
  "PROJECT's app, if it's open."
  (and project (gethash (agent-workspace--root project) agent-workspace--apps)))

(defun agent-workspace--app-buffers (project)
  "PROJECT's app's own buffers, live."
  (when-let* ((app (agent-workspace--app project)))
    (setf (agent-workspace--app-own app)
          (seq-filter #'buffer-live-p (agent-workspace--app-own app)))))

(defun agent-workspace--app-buffer-add (project buffer)
  "BUFFER one of PROJECT's app's own (killed with it, in its workspace)."
  (when-let* ((app (agent-workspace--app project)))
    (cl-pushnew buffer (agent-workspace--app-own app))
    (agent-workspace--persp-add project buffer)))

(defun agent-workspace-workspace-name (project)
  "The name of PROJECT's crew's workspace: \"crew · doom\";
another crew's open of the same folder name, its parent's too, \"crew ·
b/doom\". Chosen as its app is made, kept while it's open."
  (let ((key (agent-workspace--root project)))
    (or (when-let* ((app (gethash key agent-workspace--apps)))
          (agent-workspace--app-workspace app))
        (let* ((folder (directory-file-name key))
               (name (concat "crew · " (file-name-nondirectory folder)))
               (taken (delq nil (mapcar (lambda (app)
                                          (and (not (equal (agent-workspace--app-project app) key))
                                               (agent-workspace--app-workspace app)))
                                        (hash-table-values agent-workspace--apps)))))
          (if (not (member name taken))
              name
            (concat "crew · " (file-name-nondirectory (directory-file-name (file-name-directory folder)))
                    "/" (file-name-nondirectory folder)))))))

(defun agent-workspace--ordered (project)
  "PROJECT's agents in role order (the roles' order), then as they were made:
the crew's order, which never changes.  The stage has its favourites
first (`agent-workspace--stage-ordered')."
  (let ((roles (mapcar #'car (agent-workspace-roles project))))
    (seq-sort-by (lambda (agent) (or (cl-position (agent-workspace-agent-role agent) roles :test #'equal)
                                     (length roles)))
                 #'< (agent-workspace-agents project))))

(defun agent-workspace-agents-by-role (&optional project)
  "PROJECT's crew (default: the current project's) by role.
Its agents in its roles' order (`agent-workspace-roles'), those of a role
as they were made: an order that doesn't change as they work.  A builder
ada, a reviewer rex, then a builder ken, made in that order: ada, ken,
rex."
  (when-let* ((project (or project (agent-workspace-project))))
    (agent-workspace--ordered project)))

(defun agent-workspace--here ()
  "The app the current buffer or workspace is of, or nil."
  (or (when-let* ((agent (or (agent-workspace-buffer-agent)
                             (and (window-live-p (selected-window))
                                  (window-parameter (selected-window) 'agent-workspace-pane)))))
        (agent-workspace--app (agent-workspace-agent-project agent)))
      (when-let* ((project (frame-parameter nil 'agent-workspace)))
        (agent-workspace--app project))
      (seq-find (lambda (app) (memq (current-buffer) (agent-workspace--app-own app)))
                (hash-table-values agent-workspace--apps))))

(defun agent-workspace--here-or-error ()
  "The app here (see `agent-workspace--here'), or a user error."
  (or (agent-workspace--here) (user-error "Not in a crew's app (M-x agent-workspace-open opens it)")))

(defun agent-workspace--shown-p (app)
  "Non-nil if APP is laid out in a live frame."
  (let ((frame (agent-workspace--app-frame app)))
    (and (frame-live-p frame)
         (equal (frame-parameter frame 'agent-workspace) (agent-workspace--app-project app)))))

(defun agent-workspace--pulse-on-p (project)
  "Non-nil if PROJECT's app has a pulse on its stage:
`agent-workspace-pulse' on, and agents on the stage (its last bar)."
  (and (bound-and-true-p agent-workspace-pulse)
       (agent-workspace-agents project)
       (fboundp 'agent-workspace--pulse-open)))

(defun agent-workspace--pulse-open-p (app)
  "Non-nil if APP's pulse's pane is the one open on its stage."
  (and (gethash app agent-workspace--pulse-opened)
       (agent-workspace--pulse-on-p (agent-workspace--app-project app))))

(defun agent-workspace--flow-pane-some-p (project)
  "Non-nil if PROJECT has something for its flow's pane to show:
flows (flows.el), be they all left out for their errors: its pane lists
these; or scaling on (scaling.el): its pane says what that waits for and
did."
  (and (or (agent-workspace--scaling-on-p project)
           (agent-workspace-flows project)
           (agent-workspace-flow-problems project))
       t))

(defun agent-workspace--flow-pane-on-p (project)
  "Non-nil if PROJECT's app has its flow's bar on its stage:
agents on the stage, and something for its pane to show."
  (and (agent-workspace-agents project)
       (fboundp 'agent-workspace--flow-pane-open)
       (agent-workspace--flow-pane-some-p project)))

(defun agent-workspace--flow-pane-open-p (app)
  "Non-nil if APP's flow's pane is the one open on its stage."
  (and (gethash app agent-workspace--flow-pane-opened)
       (agent-workspace--flow-pane-on-p (agent-workspace--app-project app))))

(defun agent-workspace--monitors-on-p (project)
  "Non-nil if PROJECT's app has its monitors' bar on its stage:
`agent-workspace-monitors-bar' on, agents on the stage, and monitors in
the project (monitors-pane.el)."
  (and (bound-and-true-p agent-workspace-monitors-bar)
       (agent-workspace-agents project)
       (fboundp 'agent-workspace--monitors-any-p)
       (agent-workspace--monitors-any-p project)))

(defun agent-workspace--monitors-open-p (app)
  "Non-nil if APP's monitors' pane is the one open on its stage."
  (and (gethash app agent-workspace--monitors-opened)
       (agent-workspace--monitors-on-p (agent-workspace--app-project app))))

(defun agent-workspace--extra-on (project)
  "The names of the extensions' panes on PROJECT's app's stage, in order.
Those added (`agent-workspace-pane-add'), with agents on the stage:
\(machines)."
  (and agent-workspace--extra-panes
       (agent-workspace-agents project)
       (fboundp 'agent-workspace--extra-open)
       (mapcar #'car agent-workspace--extra-panes)))

(defun agent-workspace--extra-open-in (app)
  "The name of the extension's pane open on APP's stage, or nil."
  (when-let* ((name (gethash app agent-workspace--extra-opened))
              ((memq name (agent-workspace--extra-on (agent-workspace--app-project app)))))
    name))

(defun agent-workspace--activity-pane-on-p (project)
  "Non-nil if PROJECT's app has its Activity panel on its stage:
agents on the stage (room-pane.el)."
  (and agent-workspace--activity-pane-shown
       (agent-workspace-agents project)
       (fboundp 'agent-workspace--activity-pane-open)))

(defun agent-workspace--activity-pane-open-p (app)
  "Non-nil if APP's Activity panel is the one open on its stage."
  (and (gethash app agent-workspace--activity-pane-opened)
       (agent-workspace--activity-pane-on-p (agent-workspace--app-project app))))

(defun agent-workspace--fold-panels (app)
  "APP's pulse, flow, monitors, extensions' and Activity panel folded.
Whichever is open."
  (dolist (opened (list agent-workspace--pulse-opened agent-workspace--flow-pane-opened
                        agent-workspace--monitors-opened agent-workspace--extra-opened
                        agent-workspace--activity-pane-opened))
    (remhash app opened)))

(defun agent-workspace--stage-open (app)
  "What's open on APP's stage: an agent's pane, a panel's name, or nil.
:pulse its pulse's pane, :flow its flow's, :monitors its monitors', an
extension's pane its name (machines), :activity its Activity panel."
  (or (agent-workspace--app-open app)
      (and (agent-workspace--pulse-open-p app) :pulse)
      (and (agent-workspace--flow-pane-open-p app) :flow)
      (and (agent-workspace--monitors-open-p app) :monitors)
      (agent-workspace--extra-open-in app)
      (and (agent-workspace--activity-pane-open-p app) :activity)))

(defun agent-workspace--own-window-p (window app)
  "Non-nil if WINDOW is one of APP's own:
its issue list, its minimap, its room, a pane, a bar or an agent's Agent
UI view on its stage."
  (or (window-parameter window 'agent-workspace-pane)
      (window-parameter window 'agent-workspace-room)
      (and (fboundp 'agent-ui-pane-window-p) (agent-ui-pane-window-p window))
      (memq (window-buffer window) (agent-workspace--app-buffers (agent-workspace--app-project app)))))

(defun agent-workspace--others (app &optional frame)
  "FRAME's windows (the selected frame's) that aren't APP's own:
a popup (the *Messages* an echo area click opens, help, *Warnings*), a
window something else split off."
  (seq-remove (lambda (window) (agent-workspace--own-window-p window app))
              (window-list frame 'nomini (frame-first-window frame))))

;; ====== ITS WORKSPACE ======

(defun agent-workspace--persp-p ()
  "Non-nil if workspaces (persp-mode's) are on."
  (and (bound-and-true-p persp-mode) (fboundp 'persp-frame-switch)))

(defun agent-workspace--switch (name)
  "The selected frame's workspace NAME (made if it isn't there).

The selected frame's workspace NAME (made if it isn't there), as
persp-mode switches."
  (unless (persp-get-by-name name *persp-hash* nil)
    (persp-add-new name))
  (persp-frame-switch name))

(defun agent-workspace--workspace ()
  "The current workspace's name, or nil."
  (and (agent-workspace--persp-p) (safe-persp-name (get-current-persp))))

(defun agent-workspace--persp-add (project buffer)
  "BUFFER in PROJECT's crew's workspace, if there is one."
  (when-let* (((agent-workspace--persp-p))
              (persp (persp-get-by-name (agent-workspace-workspace-name project)))
              ((not (symbolp persp))))
    (condition-case nil (persp-add-buffer buffer persp nil nil) (error nil))))

(defun agent-workspace--crew-workspace-p (name)
  "The project whose crew's workspace NAME is, or nil."
  (seq-find (lambda (project) (equal (agent-workspace-workspace-name project) name))
            (hash-table-keys agent-workspace--apps)))

;; WHERE q GOES BACK TO: the workspace the frame entered the crew's from,
;; however it did (`agent-workspace-open', Doom's workspace keys); that one
;; gone, the one left last, else any other. Never a new one while another
;; is there: persp-mode makes one with the windows the frame shows, the
;; crew's.

(defvar agent-workspace--workspaces-left nil
  "The workspaces frames switched away from, by name, the latest first.")

(defun agent-workspace--workspace-switch-h (name frame-or-window)
  "FRAME-OR-WINDOW switching to workspace NAME: the one it leaves noted.
A frame entering a crew's workspace from one that isn't a crew's (Doom's
workspace keys, `persp-frame-switch') goes back there on q, as
`agent-workspace-open' records it.  From another crew's, the frame keeps
the one it came from before: two crews left in turn never send it from
one to the other.  In `persp-before-switch-functions'."
  (when-let* (((framep frame-or-window))
              (from (safe-persp-name (get-current-persp frame-or-window)))
              ((not (equal from name))))
    (setq agent-workspace--workspaces-left (cons from (delete from agent-workspace--workspaces-left)))
    (when (and (agent-workspace--crew-workspace-p name)
               (not (agent-workspace--crew-workspace-p from)))
      (set-frame-parameter frame-or-window 'agent-workspace-came-from from))))

(defun agent-workspace--workspace-back-to (from)
  "The workspace the selected frame goes back to, or nil if none is there.
FROM, the one it came from, if it's still there; else the one left last
that is, else any other, neither a crew's nor persp-mode's own
\(\"none\").  Never the current one.  FROM \"doom\" killed, \"web\" left
before it: \"web\"."
  (let ((names (persp-names))
        (current (agent-workspace--workspace)))
    (seq-find (lambda (name) (and (member name names) (not (equal name current))))
              (cons from (seq-remove (lambda (name)
                                       (or (equal name (bound-and-true-p persp-nil-name))
                                           (agent-workspace--crew-workspace-p name)))
                                     (append agent-workspace--workspaces-left names))))))

(defun agent-workspace--workspace-back (from)
  "The selected frame back from a crew's workspace, to FROM if it's there.
Else another (see `agent-workspace--workspace-back-to'); none there, the
main one made (`+workspaces-main', else \"main\"), one window showing the
fallback buffer (Doom's, else *scratch*), not the crew's windows."
  (if-let* ((back (agent-workspace--workspace-back-to from)))
      (persp-frame-switch back)
    (agent-workspace--switch (or (bound-and-true-p +workspaces-main) "main"))
    (agent-workspace--one-window (selected-frame))
    (switch-to-buffer (if (fboundp 'doom-fallback-buffer) (doom-fallback-buffer) (get-scratch-buffer-create))
                      nil t)))

(defun agent-workspace--app-make (project)
  "PROJECT's app, made:
its workspace's name chosen then (`agent-workspace-workspace-name')."
  (let ((name (agent-workspace-workspace-name project)))
    (agent-workspace--make-app :project (agent-workspace--root project) :workspace name)))

;; ====== OPENING, LEAVING, CLOSING ======

(defun agent-workspace--read-project ()
  "A project read in the minibuffer: one projectile or project.el knows."
  (let ((projects (delete-dups
                   (append (and (fboundp 'projectile-relevant-known-projects)
                                (condition-case nil (projectile-relevant-known-projects) (error nil)))
                           (and (fboundp 'project-known-project-roots)
                                (condition-case nil (project-known-project-roots) (error nil)))))))
    (expand-file-name (completing-read "The crew of: " projects nil t))))

(defun agent-workspace-open (&optional here)
  "Open the crew of the project you're in, in its own workspace.

Open the crew of the project you're in, in its own workspace (\"crew ·
PROJECT\"); outside a project, asked which (one not a git repository, or
without a commit, says why it has no crew). HERE (a prefix argument): in
the window you're in, the workspace kept (q gives its windows back). A
saved crew \(crew.json) is started again; a new one opens empty: c makes
its first agent, nothing asked."
  (interactive "P")
  (let* ((dir (or (agent-workspace-project)
                  (and (fboundp 'project-current) (condition-case nil (project-root (project-current)) (error nil)))
                  (and (fboundp 'projectile-project-root) (condition-case nil (projectile-project-root) (error nil)))
                  (agent-workspace--read-project)))
         (reason (agent-workspace-no-crew-reason dir)))
    (if reason
        (if agent-workspace-no-crew-function
            (funcall agent-workspace-no-crew-function dir reason)
          (user-error "No crew in %s: %s" (abbreviate-file-name dir) reason))
      (let* ((project (agent-workspace-project dir))
             (app (agent-workspace--app project))
             (new (not app)))
        ;; Its crew running in another Emacs: refused, saying where.
        (unless (agent-workspace-agents project)
          (agent-workspace--crew-lock-check project))
        (unless app
          (setq app (agent-workspace--app-make project))
          (puthash (agent-workspace--root project) app agent-workspace--apps)
          ;; Its .beads watched: its issue list fetched again as it changes.
          (when (fboundp 'agent-workspace--beads-watch-update)
            (agent-workspace--beads-watch-update project)))
        ;; Where q goes back to: this frame's (another frame showing it is
        ;; given its own back as it's laid out here).
        (let ((from (agent-workspace--workspace)))
          (if (and (agent-workspace--persp-p) (not here))
              (progn
                (unless (equal from (agent-workspace-workspace-name project))
                  (set-frame-parameter nil 'agent-workspace-came-from from))
                (agent-workspace--switch (agent-workspace-workspace-name project)))
            (unless (equal (frame-parameter nil 'agent-workspace) (agent-workspace--app-project app))
              (set-frame-parameter nil 'agent-workspace-came-from (current-window-configuration)))))
        (when new
          (agent-workspace--run-hook-until-success agent-workspace--open-handlers 'agent-workspace-open-functions project))
        (agent-workspace--issues-buffer project)
        (agent-workspace-layout app)
        (agent-workspace--issues-refresh project)
        (when-let* ((window (get-buffer-window (agent-workspace--issues-buffer project))))
          (select-window window))
        app))))

(defun agent-workspace-open-here ()
  "Open the crew of the project you're in, in the window you're in.

Open the crew of the project you're in, in the window you're in (see
`agent-workspace-open')."
  (interactive)
  (agent-workspace-open t))

(defun agent-workspace--unmark (app)
  "APP no longer laid out in its frame."
  (let ((frame (agent-workspace--app-frame app)))
    (when (and (frame-live-p frame)
               (equal (frame-parameter frame 'agent-workspace) (agent-workspace--app-project app)))
      (set-frame-parameter frame 'agent-workspace nil))))

(defun agent-workspace--frame-back (frame &optional project)
  "FRAME (the selected one) without the app (PROJECT's: then only if it's its):
unmarked, given back what it showed before it (its windows, or its
workspace)."
  (let ((frame (or frame (selected-frame))))
    (when (and (frame-live-p frame)
               (or (not project) (equal (frame-parameter frame 'agent-workspace) project)))
      (let ((from (frame-parameter frame 'agent-workspace-came-from)))
        (set-frame-parameter frame 'agent-workspace nil)
        (set-frame-parameter frame 'agent-workspace-came-from nil)
        (cond ((window-configuration-p from)
               (set-window-configuration from))
              ((agent-workspace--persp-p)
               (with-selected-frame frame
                 (agent-workspace--workspace-back from))))))))

(defun agent-workspace-leave (&optional quiet)
  "Leave the crew's app, back where you came from, in the frame you're in.
The crew goes on (said, unless QUIET)."
  (interactive)
  (agent-workspace--here-or-error)
  (agent-workspace--frame-back (selected-frame))
  (unless quiet
    (message "The crew goes on: its lanes under treemacs, what needs you in the mode line (a click comes back)")))

;; A FILE SHOWN FROM THE APP (opened from an agent's reply, its review): where
;; you came from (the project's own workspace), not the crew's: its stage
;; arranges itself, nothing else goes in it. Shown there once what showed it
;; is over, if it's still shown then; till then in a window of the app's,
;; given its own buffer back as the app is left. Shown for a moment (a
;; preview: a window excursion, a minibuffer putting the windows back as it
;; ends), the app stays as it was. Left from inside `display-buffer', the
;; windows put back would be the app's, in the workspace you came from, and
;; leaving that would save them as its own.

(defvar agent-workspace--shown-for-now nil
  "The files shown from an app for now, to show where you came from.
Plists, the newest first: (:frame FRAME :project PROJECT :buffer FILE'S
:window WINDOW :was BUFFER :start START :point POINT :at POINT :depth
DEPTH): WINDOW's own BUFFER, START and POINT, the file's POINT as shown
there, the `recursion-depth' then.")

(defun agent-workspace--shown-elsewhere-p (buffer-or-name _action)
  "Non-nil if BUFFER-OR-NAME, a file's buffer, is shown from a crew's app."
  (and (agent-workspace-frame-p)
       (buffer-local-value 'buffer-file-name (get-buffer buffer-or-name))
       (agent-workspace--here)
       t))

(defun agent-workspace--for-now-window (frame)
  "FRAME's window to show a file in for now, or nil:
the selected one if it's a plain one (not a side window, dedicated or an
Agent UI pane), else its tallest plain one."
  (let ((windows (seq-remove (lambda (window)
                               (or (window-parameter window 'window-side)
                                   (window-dedicated-p window)
                                   (and (fboundp 'agent-ui-pane-window-p) (agent-ui-pane-window-p window))))
                             (window-list frame 'nomini))))
    (if (memq (frame-selected-window frame) windows)
        (frame-selected-window frame)
      (car (seq-sort-by #'window-total-height #'> windows)))))

(defun agent-workspace--window-own (window buffer)
  "WINDOW's own buffer, its start and point: (BUFFER START POINT), or nil.
Showing BUFFER already (switched to by a hook of `find-file':
persp-mode's), the one it showed before."
  (if (not (eq (window-buffer window) buffer))
      (list (window-buffer window) (window-start window) (window-point window))
    (when-let* ((before (seq-find (lambda (entry) (not (eq (car entry) buffer)))
                                  (window-prev-buffers window))))
      (list (car before) (marker-position (nth 1 before)) (marker-position (nth 2 before))))))

(defun agent-workspace--display-elsewhere (buffer _alist)
  "Show BUFFER, a file, where you came from: the app left (the crew goes on).
Once what shows it is over, if it's still shown (see above); till then
in a window of the app's.  A `display-buffer' action."
  (if-let* ((window (agent-workspace--for-now-window (selected-frame))))
      (pcase-let ((`(,was ,start ,point) (agent-workspace--window-own window buffer)))
        (unless agent-workspace--shown-for-now
          (run-at-time 0 nil #'agent-workspace--show-elsewhere))
        (set-window-buffer window buffer)
        (push (list :frame (selected-frame) :project (frame-parameter nil 'agent-workspace)
                    :buffer buffer :window window :was was :start start :point point
                    :at (window-point window) :depth (recursion-depth))
              agent-workspace--shown-for-now)
        window)
    (agent-workspace-leave t)
    (display-buffer buffer)))

(defun agent-workspace--shown-for-now-p (entry)
  "Non-nil if ENTRY's file is still shown in its window, for now."
  (let ((window (plist-get entry :window)))
    (and (window-live-p window) (eq (window-buffer window) (plist-get entry :buffer)))))

(defun agent-workspace--show-elsewhere ()
  "The files shown from an app for now, shown where you came from:
those still shown (see above), their windows given their own buffers
back, the app left.  Not while a command, a minibuffer or a recursive
edit goes on: what showed them may yet put the windows back (tried again
every half second)."
  (when-let* ((entries agent-workspace--shown-for-now))
    (if (or this-command (> (minibuffer-depth) 0)
            (> (recursion-depth) (apply #'min (mapcar (lambda (entry) (plist-get entry :depth)) entries))))
        (run-at-time 0.5 nil #'agent-workspace--show-elsewhere)
      (setq agent-workspace--shown-for-now nil)
      (let ((shown (seq-filter #'agent-workspace--shown-for-now-p entries))
            (left nil))
        ;; Each window's own buffer back, the newest first (one that showed
        ;; two in turn: its own last): the app's windows as they were, saved
        ;; so as it's left.
        (dolist (entry entries)
          (when (agent-workspace--shown-for-now-p entry)
            (let ((window (plist-get entry :window)))
              (plist-put entry :now (window-point window))
              (plist-put entry :selected (eq window (frame-selected-window (window-frame window))))
              (when (buffer-live-p (plist-get entry :was))
                (set-window-buffer window (plist-get entry :was))
                (set-window-start window (plist-get entry :start) t)
                (set-window-point window (plist-get entry :point))))))
        (dolist (entry (reverse shown))
          (let ((frame (plist-get entry :frame)))
            (when (and (frame-live-p frame) (not (memq frame left))
                       (equal (frame-parameter frame 'agent-workspace) (plist-get entry :project)))
              (agent-workspace--frame-back frame)
              (push frame left))
            (when (and (memq frame left) (frame-live-p frame))
              (with-selected-frame frame
                (when-let* ((window (display-buffer (plist-get entry :buffer))))
                  ;; Moved there (a link's line): there now too.
                  (unless (eql (plist-get entry :now) (plist-get entry :at))
                    (set-window-point window (plist-get entry :now)))
                  (when (plist-get entry :selected)
                    (select-window window)))))))))))

(defconst agent-workspace--display-rule
  '(agent-workspace--shown-elsewhere-p (agent-workspace--display-elsewhere))
  "The `display-buffer-alist' rule showing a file from a crew's app.
Shown where you came from.  Added by `agent-workspace-mode'.")


(defun agent-workspace--one-window (frame)
  "FRAME down to one plain window, selected: that window.
Its first that isn't a side window, the app's window parameters and
dedication off it; every other deleted, side windows too."
  (with-selected-frame frame
    (let ((ignore-window-parameters t)
          (window (or (seq-find (lambda (window) (not (window-parameter window 'window-side)))
                                (window-list frame 'nomini))
                      (frame-first-window frame))))
      (select-window window)
      (dolist (parameter '(window-side header-line-format mode-line-format tab-line-format agent-workspace-pane))
        (set-window-parameter window parameter nil))
      (set-window-dedicated-p window nil)
      (delete-other-windows window)
      window)))

(defun agent-workspace--close-app (project)
  "Close PROJECT's app:
its windows, then the crew (every agent exits), then its buffers.  Its
workspace is left to its caller."
  (when-let* ((app (agent-workspace--app project)))
    (let ((agent-workspace--closing t)
          (buffers (agent-workspace--app-buffers project))
          ;; Laid out in its frame now: not if you left it (q) and that frame
          ;; shows something else (its workspace killed from another).
          (here (agent-workspace--shown-p app)))
      (remhash (agent-workspace--root project) agent-workspace--apps)
      (agent-workspace--unmark app)
      ;; Its windows first: a dedicated window's buffer killed errs, and the
      ;; windows freed fill with other buffers. Its frame (the app had it
      ;; whole), if it still shows it, down to one window, showing something
      ;; else; elsewhere, its buffers' windows deleted.
      (let ((ignore-window-parameters t)
            (frame (agent-workspace--app-frame app))
            (shown (append buffers (delq nil (mapcar #'agent-workspace-agent-buffer
                                                     (agent-workspace-agents project))))))
        (when (and here (frame-live-p frame))
          (with-selected-frame frame
            (let ((window (agent-workspace--one-window frame)))
              (when (memq (window-buffer window) shown)
                (switch-to-buffer (other-buffer (window-buffer window) t) t)))))
        (dolist (buffer shown)
          (dolist (window (get-buffer-window-list buffer nil t))
            (condition-case nil (delete-window window) (error nil)))))
      (agent-workspace-close project)
      ;; Its issue list's bd commands stopped: nothing written in the project
      ;; after (an example's folder deleted with its buffers).
      (when (fboundp 'agent-workspace--issues-stop)
        (agent-workspace--issues-stop project))
      ;; Its .beads no longer watched, unless an agent of it loops (a crew
      ;; with no agent closed without saying so to coordinator-dispatch.el).
      (when (fboundp 'agent-workspace--beads-watch-update)
        (agent-workspace--beads-watch-update project))
      (dolist (buffer buffers)
        (when (buffer-live-p buffer)
          (let ((kill-buffer-query-functions nil))
            (kill-buffer buffer)))))
    (agent-workspace--tick-schedule)))

(defun agent-workspace--workspace-gone-p (name)
  "Non-nil if workspace NAME isn't there: killed, or never made."
  (not (persp-get-by-name name *persp-hash* nil)))

(defun agent-workspace--workspace-kill (name kill)
  "Workspace NAME killed by KILL, a function of NAME: nil, or why it stays.
Gone, before KILL or after it, nil, whatever KILL signalled; still
there, KILL's error as a string (\"Wrong type argument: listp, 1\"), or
\"still there\" when it signalled none."
  (unless (agent-workspace--workspace-gone-p name)
    (let ((why (condition-case err
                   (progn (funcall kill name) nil)
                 (error (error-message-string err)))))
      (unless (agent-workspace--workspace-gone-p name)
        (or why "still there")))))

(defun agent-workspace--workspace-kill-again (name from)
  "Workspace NAME killed again, as Doom's SPC TAB d kills it: nil, or why not.
The selected frame out of it first (back to FROM, see
`agent-workspace--workspace-back'), then Doom's `+workspace-kill' when
it's there, else `persp-kill' once more."
  (agent-workspace--workspace-kill
   name (lambda (name)
          (when (equal (agent-workspace--workspace) name)
            (agent-workspace--workspace-back from))
          (if (fboundp '+workspace-kill)
              (+workspace-kill name)
            (persp-kill name)))))

(defun agent-workspace-quit ()
  "Close the crew's app at once, asking nothing:
every agent exits (no process of theirs left), its windows, buffers and
workspace go, and you're back where you came from.  Its worktrees and
its saved crew stay.

Its workspace not killed, the error said, and killed again as Doom's
SPC TAB d kills it (`agent-workspace--workspace-kill-again'); not
killed then either, said, and the crew not said to be closed."
  (interactive)
  (let* ((app (agent-workspace--here-or-error))
         (project (agent-workspace--app-project app))
         (from (frame-parameter nil 'agent-workspace-came-from))
         (name (agent-workspace-workspace-name project))
         (crew (file-name-nondirectory (directory-file-name project)))
         (failed nil)
         (failed-again nil))
    (set-frame-parameter nil 'agent-workspace-came-from nil)
    (agent-workspace--close-app project)
    (cond ((window-configuration-p from)
           (set-window-configuration from))
          ((agent-workspace--persp-p)
           (let ((agent-workspace--closing t))
             (when (equal (agent-workspace--workspace) name)
               (agent-workspace--workspace-back from))
             (when (setq failed (agent-workspace--workspace-kill name #'persp-kill))
               (message "The crew's workspace %s wasn't killed (%s): killing it again" name failed)
               (setq failed-again (agent-workspace--workspace-kill-again name from))))))
    (cond (failed-again
           (message "The crew of %s: its agents exited, but its workspace %s wasn't killed (%s)" crew name failed-again))
          (failed
           (message "The crew of %s is closed, its workspace %s killed at the second try" crew name))
          (t
           (message "The crew of %s is closed" crew)))))

(defun agent-workspace--workspace-killed-h (persp &rest _)
  "A crew's workspace killed however (persp-mode's `persp-kill'...):
PERSP, its app closed, every agent exiting.  In
`persp-before-kill-functions'."
  (unless agent-workspace--closing
    (when-let* ((project (agent-workspace--crew-workspace-p (safe-persp-name persp))))
      (agent-workspace--close-app project))))

(defun agent-workspace--workspace-shown-h (&rest _)
  "A workspace now current: a crew's laid out again;
any other frees its frame of the app.  In `persp-activated-functions'."
  (let ((project (agent-workspace--crew-workspace-p (agent-workspace--workspace))))
    (dolist (app (hash-table-values agent-workspace--apps))
      (unless (equal (agent-workspace--app-project app) project)
        (when (eq (agent-workspace--app-frame app) (selected-frame))
          (agent-workspace--unmark app))))
    (when project
      (let ((app (agent-workspace--app project)))
        (run-at-time 0 nil (lambda ()
                             (when (and (agent-workspace--app project)
                                        (equal (agent-workspace--workspace)
                                               (agent-workspace-workspace-name project)))
                               (agent-workspace-layout app))))))))


;; ====== THE LAYOUT ======

(defun agent-workspace--plan (app)
  "What decides APP's layout: laid out anew when it changes.
Asked at each change of an agent (its state, its usage...): its role
files, its agents' order, checked once a second at most
\(`agent-workspace--roles-checked')."
  (let ((open (agent-workspace--app-open app))
        (agent-workspace--roles-checked (or agent-workspace--roles-checked t)))
    (list (frame-width) (frame-height) (agent-workspace--app-view app)
          (agent-workspace--stage-ordered (agent-workspace--app-project app))
          open
          ;; Its pulse: on, its pane open.
          (and (agent-workspace--pulse-on-p (agent-workspace--app-project app))
               (if (agent-workspace--pulse-open-p app) 'open 'folded))
          ;; Its flow's bar: on, its pane open.
          (and (agent-workspace--flow-pane-on-p (agent-workspace--app-project app))
               (if (agent-workspace--flow-pane-open-p app) 'open 'folded))
          ;; Its monitors' bar: on, their pane open.
          (and (agent-workspace--monitors-on-p (agent-workspace--app-project app))
               (if (agent-workspace--monitors-open-p app) 'open 'folded))
          ;; Its extensions' panes: those there, the one open.
          (cons (agent-workspace--extra-open-in app) (agent-workspace--extra-on (agent-workspace--app-project app)))
          ;; Its Activity panel: on, open.
          (and (agent-workspace--activity-pane-on-p (agent-workspace--app-project app))
               (if (agent-workspace--activity-pane-open-p app) 'open 'folded))
          (mapcar (lambda (agent) (buffer-live-p (agent-workspace-agent-buffer agent)))
                  (agent-workspace-agents (agent-workspace--app-project app)))
          ;; Its open pane's Agent UI: its views, full size.
          (and open (list (agent-workspace-agent-tabs open) (agent-workspace--full-p open))))))

(defun agent-workspace--sizes-now (frame)
  "FRAME's windows' sizes:
\(FRAME-SIZE ROOT-HEIGHT WINDOWS...), ROOT-HEIGHT its windows' height
above the echo area."
  (cons (cons (frame-width frame) (frame-height frame))
        (cons (window-total-height (frame-root-window frame))
              ;; From its first window: the list starts from the selected one.
              (mapcar (lambda (window) (list (window-total-width window) (window-total-height window)))
                      (window-list frame 'nomini (frame-first-window frame))))))

(defun agent-workspace--settle (app agents)
  "APP's selection among AGENTS:
the selected agent gone (or none yet), the first selected, its pane
open (unless one of the panels is: the pulse's, an extension's...); an
open pane whose agent went, none; an agent's pane open, those folded.
Full size only while its pane is the open one, with something to show."
  (unless (memq (agent-workspace--app-selected app) agents)
    (setf (agent-workspace--app-selected app) (car agents)
          ;; One of the panels' open: it stays.
          (agent-workspace--app-open app) (unless (or (agent-workspace--pulse-open-p app)
                                                      (agent-workspace--flow-pane-open-p app)
                                                      (agent-workspace--monitors-open-p app)
                                                      (agent-workspace--extra-open-in app)
                                                      (gethash app agent-workspace--activity-pane-opened))
                                            (car agents))))
  (unless (memq (agent-workspace--app-open app) agents)
    (setf (agent-workspace--app-open app) nil))
  ;; An agent's pane open: the panels folded.
  (when (agent-workspace--app-open app)
    (agent-workspace--fold-panels app))
  (let ((full (agent-workspace--app-full app)))
    (unless (and full (eq full (agent-workspace--app-open app)) (agent-workspace-agent-tabs full))
      (setf (agent-workspace--app-full app) nil))))

(defun agent-workspace--clear (app base)
  "The selected frame's windows deleted but BASE and some side windows.
The side windows that aren't APP's own (a popup: the *Messages* an echo
area click opens, help, *Warnings*) stay as they are, the app laid out in
the room they leave.  A window Emacs can't delete: those go too, BASE
alone left."
  (let ((ignore-window-parameters t)
        (kept (seq-filter (lambda (window) (window-parameter window 'window-side))
                          (agent-workspace--others app))))
    (if (not kept)
        (delete-other-windows base)
      (condition-case nil
          (dolist (window (window-list nil 'nomini))
            (unless (or (eq window base) (memq window kept) (not (window-live-p window)))
              (delete-window window)))
        ;; One Emacs can't delete ("Deletion failed": the windows left can't
        ;; fill its room, a fixed or preserved size in the way): those kept
        ;; go too, the app laid out all the same.
        (error (delete-other-windows base))))))

(defun agent-workspace-layout (&optional app)
  "APP (the one here) laid out anew in the selected frame:
its issues on the left, its stage beside them, the selected agent's pane
open.  A popup open (see `agent-workspace--clear') stays, the app laid
out beside it.  The cursor stays in the buffer it was in (the selected
window's, whatever buffer is current: a timer's, a canvas's being
shown)."
  (interactive)
  (agent-workspace--headers-stale)
  (let* ((app (or app (agent-workspace--here-or-error)))
         (project (agent-workspace--app-project app))
         ;; Its agents' order, each bar's glyphs: role files checked once.
         (agent-workspace--roles-checked (or agent-workspace--roles-checked t))
         (agents (agent-workspace--stage-ordered project))
         (was (window-buffer (selected-window)))
         ;; Shown anew (opened, come back to), not laid out again where it was.
         (anew (not (agent-workspace--shown-p app)))
         ;; Its panes shown again where they were (laid out again, not anew).
         (agent-workspace--pane-places (and (not anew) (agent-workspace--pane-places (selected-frame))))
         (base (progn
                 ;; Agent UI's views out first (put back in the open pane):
                 ;; one of them is no base.
                 (when (fboundp 'agent-ui-pane-detach)
                   (agent-ui-pane-detach (selected-frame)))
                 (or (seq-find (lambda (window) (not (window-parameter window 'window-side)))
                               (window-list nil 'nomini))
                     (frame-first-window)))))
    (agent-workspace--settle app agents)
    ;; Laid out in another frame before: that one given back what it showed
    ;; (its windows restored there: this frame selected after).
    (let ((old (agent-workspace--app-frame app)))
      (unless (eq old (selected-frame))
        (with-selected-frame (selected-frame)
          (agent-workspace--frame-back old project))))
    (set-frame-parameter nil 'agent-workspace project)
    (setf (agent-workspace--app-frame app) (selected-frame))
    (agent-workspace--clear app base)
    (dolist (parameter '(window-side agent-workspace-room agent-workspace-pane agent-workspace-side
                         agent-workspace-bar))
      (set-window-parameter base parameter nil))
    (set-window-dedicated-p base nil)
    (let ((issues (display-buffer-in-side-window
                   (agent-workspace--issues-buffer project)
                   `((side . left) (slot . 0) (window-width . ,(agent-workspace--issues-width-now (selected-frame)))
                     (dedicated . t) (preserve-size . (t . nil))
                     (window-parameters . ((no-delete-other-windows . t)
                                           (mode-line-format . none) (tab-line-format . none)))))))
      (ignore issues))
    ;; The minimap: under the issue list.
    (when (fboundp 'agent-workspace--minimap-place)
      (agent-workspace--minimap-place app))
    ;; The issue read below the list (RET: issues-reader.el), between it and
    ;; the minimap.
    (when (fboundp 'agent-workspace--reader-below-place)
      (agent-workspace--reader-below-place app))
    (agent-workspace--hint-draw project agents)
    ;; The Activity panel full size (V): all of the stage's place.
    (when (fboundp 'agent-workspace--activity-pane-place)
      (setq base (agent-workspace--activity-pane-place app base)))
    (setf (agent-workspace--app-windows app)
          (cond
           ((not base) nil)
           ;; The branches to merge in the stage's place (b:
           ;; worktree-branches.el).
           ((and (eq (agent-workspace--app-view app) 'branches) (fboundp 'agent-workspace--branches-place))
            (agent-workspace--branches-place app base anew)
            nil)
           ;; An issue read in the stage's place (RET in the list, o:
           ;; issues-reader.el).
           ((and (eq (agent-workspace--app-view app) 'reader) (fboundp 'agent-workspace--reader-place))
            (agent-workspace--reader-place app base)
            nil)
           (agents
            (agent-workspace--stack base agents (agent-workspace--stage-open app)))
           (t (set-window-buffer base (agent-workspace--hint-buffer project))
              (dolist (parameter '(header-line-format mode-line-format tab-line-format))
                (set-window-parameter base parameter 'none))
              (list base))))
    (dolist (buffer (cons (agent-workspace--issues-buffer project)
                          (delq nil (mapcar #'agent-workspace-agent-buffer agents))))
      (agent-workspace--persp-add project buffer))
    (setf (agent-workspace--app-plan app) (agent-workspace--plan app)
          (agent-workspace--app-sizes app) (agent-workspace--sizes-now (selected-frame))
          (agent-workspace--app-others app) (agent-workspace--others app))
    (agent-workspace--issues-redraw project)
    (when-let* ((window (get-buffer-window was)))
      (select-window window))
    (agent-workspace--extra-sync)
    (agent-workspace--tick-schedule)
    app))

(defun agent-workspace--retile (app)
  "APP's stage sized again (its selection, an open pane changed):
its windows made anew where they were, the issue list and the cursor
kept; laid out anew when the stage isn't as it was.  Nothing while it
isn't shown (the Activity panel full size, the branches or an issue in
its place): laid out as it comes back."
  (let ((windows (agent-workspace--app-windows app)))
    (cond
     ((not (eq (agent-workspace--app-view app) 'stage)))
     ((not (and (agent-workspace--shown-p app)
                windows (cl-every #'window-live-p windows)
                (eq (window-frame (car windows)) (selected-frame))))
      (when (agent-workspace--shown-p app) (agent-workspace-layout app)))
     (t
      (let* ((was (selected-window))
             (buffer (window-buffer was))
             (point (window-point was))
             ;; Its agents' order, each bar's glyphs: role files checked once.
             (agent-workspace--roles-checked (or agent-workspace--roles-checked t))
             (agents (agent-workspace--stage-ordered (agent-workspace--app-project app)))
             (first (car windows))
             ;; Its open pane shown again where it was.
             (agent-workspace--pane-places (agent-workspace--pane-places (selected-frame))))
        ;; Agent UI's views out (put back in the open pane).
        (when (fboundp 'agent-ui-pane-detach)
          (agent-ui-pane-detach (selected-frame)))
        (let ((ignore-window-parameters t))
          (dolist (window (cdr windows))
            (when (window-live-p window) (delete-window window))))
        (agent-workspace--settle app agents)
        (if (not agents)
            (agent-workspace-layout app)
          (setf (agent-workspace--app-windows app)
                (agent-workspace--stack first agents (agent-workspace--stage-open app)))
          (setf (agent-workspace--app-plan app) (agent-workspace--plan app)
                (agent-workspace--app-sizes app) (agent-workspace--sizes-now (selected-frame))
                (agent-workspace--app-others app) (agent-workspace--others app))
          ;; The cursor in the buffer it was in, at its place: not the
          ;; window it was in, which may show another now (the first pane's
          ;; side window, before, kept as the stage's area).
          (let ((window (or (and (window-live-p was) (eq (window-buffer was) buffer) was)
                            (get-buffer-window buffer)
                            (and (window-live-p was) was)
                            (get-buffer-window (agent-workspace--issues-buffer (agent-workspace--app-project app)))
                            (selected-window))))
            (select-window window)
            (when (and (eq (window-buffer window) buffer) (not (eq window was)))
              (set-window-point window point)))
          (agent-workspace--extra-sync)
          (force-mode-line-update t)))))))

(defun agent-workspace--redraw (app)
  "APP's bars, issue list and header lines drawn again (nothing laid out).
Its frame's mode and header lines made again; every frame's only when
its crew's tally changed (`agent-workspace--tally-said').  Its role
files checked once a second at most (`agent-workspace--roles-checked')."
  (let ((agent-workspace--roles-checked (or agent-workspace--roles-checked t)))
    (agent-workspace--headers-stale)
    (when (agent-workspace--shown-p app)
      (dolist (window (window-list (agent-workspace--app-frame app) 'nomini))
        (with-current-buffer (window-buffer window)
          (when agent-workspace--bar-of
            (agent-workspace--bar-draw window))
          (force-mode-line-update)))
      ;; Its pulse: its bar, its pane (pulse.el).
      (when (fboundp 'agent-workspace--pulse-redraw)
        (agent-workspace--pulse-redraw app))
      ;; Its flow: its bar, its pane (flow-pane.el).
      (when (fboundp 'agent-workspace--flow-pane-redraw)
        (agent-workspace--flow-pane-redraw app))
      ;; Its monitors: their bar, their pane (monitors-pane.el).
      (when (fboundp 'agent-workspace--monitors-redraw)
        (agent-workspace--monitors-redraw app))
      ;; Its extensions' panes: their bars, the open one (extra-pane.el).
      (when (fboundp 'agent-workspace--extra-redraw)
        (agent-workspace--extra-redraw app))
      ;; Its Activity panel: its bar, its header (room-pane.el).
      (when (fboundp 'agent-workspace--activity-pane-redraw)
        (agent-workspace--activity-pane-redraw app))
      (agent-workspace--issues-redraw (agent-workspace--app-project app))
      (agent-workspace--tally-said app))))

(defun agent-workspace--redraw-lines (app agents)
  "AGENTS' lines in APP drawn again.

AGENTS' lines in APP drawn again, the others' kept: their bars, and their
panes' header lines (their own windows' only).  AGENTS is a list: those
working, whose turn's time ticked (`agent-workspace--tick'), or one whose
context's usage changed (at each of its tool calls), or held or freed at
rest.  Not the issue
list, nor any other mode line.  Its role files checked once a second at
most (`agent-workspace--roles-checked')."
  (dolist (agent agents)
    (agent-workspace--headers-stale agent))
  (when (agent-workspace--shown-p app)
    (dolist (window (window-list (agent-workspace--app-frame app) 'nomini))
      (with-current-buffer (window-buffer window)
        (when (memq (or (agent-workspace-buffer-agent) (window-parameter window 'agent-workspace-pane)) agents)
          (cond (agent-workspace--bar-of (agent-workspace--bar-draw window))
                ((consp (window-parameter window 'header-line-format))
                 (force-mode-line-update))))))))

(defun agent-workspace--canvas-changed (agent &optional canvas)
  "AGENT's CANVAS (its own, by default) shows something new:
in its Agent UI, in its pane if it's open and it isn't there yet."
  (when-let* ((app (agent-workspace--app (agent-workspace-agent-project agent)))
              (canvas (or canvas (agent-workspace--canvas agent)))
              ((memq canvas (agent-workspace-agent-tabs agent))))
    (when (and (eq (agent-workspace--app-open app) agent)
               (agent-workspace--shown-p app)
               (not (get-buffer-window canvas (agent-workspace--app-frame app))))
      (with-selected-frame (agent-workspace--app-frame app)
        (agent-workspace--retile app)))))

;; ====== ITS CANVAS CLOSED ======
;; An agent's canvas (its own, or another: ask) closed (q kills it) or
;; emptied (cleared, its last element removed or closed by itself, a
;; question answered): its stage laid out again at once, as for a panel
;; closed (panels.el). Its Agent UI shows the views left, else it's gone, its
;; session taking the whole pane (full size: back to its session). Never what
;; Emacs put in its window instead of a killed buffer (a dashboard). The
;; cursor, there, goes to what's there now: its first view, else its
;; session.

(defun agent-workspace--canvas-gone (canvas)
  "CANVAS, killed or emptied:
if it's a crew's agent's (its own, or another of its session's: ask),
its stage laid out again (see above)."
  (when-let* ((agent (agent-workspace--canvas-agent canvas))
              (app (agent-workspace--app (agent-workspace-agent-project agent))))
    ;; Full size, nothing else to show: back to its session.
    (when (and (eq (agent-workspace--app-full app) agent)
               (not (remq canvas (agent-workspace-agent-tabs agent))))
      (setf (agent-workspace--app-full app) nil))
    (run-at-time 0 nil #'agent-workspace--canvas-gone-later agent
                 (eq (agent-workspace--window-agent (selected-window)) agent))))

(defun agent-workspace--canvas-gone-later (agent focused)
  "AGENT's canvas gone, done with: its stage laid out again;
FOCUSED (the cursor was in its pane), the cursor in its Agent UI, else
in its session."
  (agent-workspace--changed agent 'canvas)
  (when-let* ((focused)
              (app (agent-workspace--app (agent-workspace-agent-project agent)))
              ((agent-workspace--shown-p app))
              (window (or (agent-workspace--views-window agent)
                          (let ((session (agent-workspace-agent-buffer agent)))
                            (and (buffer-live-p session)
                                 (get-buffer-window session (agent-workspace--app-frame app)))))))
    (select-window window)))

(defun agent-workspace--canvas-killed-h ()
  "A canvas killed showing something: said to the stage (see above).
In its `kill-buffer-hook'."
  (when (agent-ui-canvas-shows-p (current-buffer))
    (agent-workspace--canvas-gone (current-buffer))))

(defun agent-workspace--canvas-made-h ()
  "A canvas made: its kill said to the stage.  In `agent-ui-canvas-hook'."
  (add-hook 'kill-buffer-hook #'agent-workspace--canvas-killed-h nil t))

(defun agent-workspace--canvas-emptied-h ()
  "A canvas changed, emptied: said to the stage (see above).
In `agent-ui-changed-hook'."
  (unless (agent-ui-canvas-shows-p (current-buffer))
    (agent-workspace--canvas-gone (current-buffer))))

;; ====== A VIEW CLOSED OR KILLED ======
;; A view of the app's (the issue reader, the branches, the pulse's pane)
;; closed with q, or killed however (C-x k, `kill-buffer'): the app laid
;; out again, the cursor back where it was before it opened. Killed, once
;; the kill is done (Emacs has put another buffer in its window by then, or
;; deleted it), and only if the app is still open: its own file gives the
;; app's view back first, in the view's `kill-buffer-hook'.

(defun agent-workspace--view-closed (app back)
  "APP laid out again, a view of its closed: the cursor back in BACK.
BACK, the buffer the cursor was in as the view opened (the issue list,
where RET was); gone or not shown, the open pane's agent's session, else
the issue list."
  (let ((open (agent-workspace--app-open app)))
    (agent-workspace-layout app)
    (when-let* ((window (or (and (buffer-live-p back) (get-buffer-window back))
                            (and open (get-buffer-window (agent-workspace-agent-buffer open)))
                            (get-buffer-window (agent-workspace--issues-buffer (agent-workspace--app-project app))))))
      (select-window window))))

(defun agent-workspace--view-killed (app back)
  "A view of APP's, the current buffer, killed: APP laid out again after.
Once the kill is done: the cursor, if it was in the view, back in BACK
\(see `agent-workspace--view-closed').  Called from its
`kill-buffer-hook', APP's view given back."
  (run-at-time 0 nil #'agent-workspace--view-killed-later app back
               (eq (window-buffer (selected-window)) (current-buffer))))

(defun agent-workspace--view-killed-later (app back focused)
  "APP laid out again, a view of its killed; FOCUSED, the cursor in BACK.
If APP is still open and shown, in its frame; while the minibuffer is
active, once it isn't (tried again every half second)."
  (when (and (eq (agent-workspace--app (agent-workspace--app-project app)) app)
             (agent-workspace--shown-p app))
    (if (active-minibuffer-window)
        (run-at-time 0.5 nil #'agent-workspace--view-killed-later app back focused)
      (with-selected-frame (agent-workspace--app-frame app)
        (if focused
            (agent-workspace--view-closed app back)
          (agent-workspace-layout app))))))


;; ====== A FRAME RESIZED, A BORDER DRAGGED ======

(defun agent-workspace--resized-h (frame)
  "FRAME, an app's, resized or a border dragged: laid out again, tiled;
after 3 layouts in 3 seconds the sizes are taken as they are (never a
loop).  A window not the app's coming (a popup) is no resize; one going,
laid out again once.  Its bars a row again first, at once
\(`agent-workspace--bars-fit'), in the sizes it then compares.  In
`window-size-change-functions'."
  (when-let* ((app (agent-workspace--app (frame-parameter frame 'agent-workspace))))
    ;; Emacs's resize by lines rounded them up to two (a popup, the frame's):
    ;; the app's own change, no resize to lay out for.
    (agent-workspace--bars-fit app frame)
    (let ((now (agent-workspace--sizes-now frame))
          (was (agent-workspace--app-sizes app)))
      (unless (equal now was)
        (let ((others (agent-workspace--others app frame))
              (before (agent-workspace--app-others app)))
          (cond
           ;; A window not the app's came or went (a popup: the *Messages* an
           ;; echo area click opens, help...): Emacs took the app's rows for
           ;; it, or gave them back; nothing dragged (taken for a drag, the
           ;; layout after it deleted the popup at once). One gone: the app
           ;; laid out again, once, its windows as they were before it came.
           ((not (seq-set-equal-p others before #'eq))
            (setf (agent-workspace--app-others app) others
                  (agent-workspace--app-sizes app) now)
            (when (seq-difference before others #'eq)
              (agent-workspace--relayout-soon app frame)))
           ;; The echo area grew or shrank (a message on several lines): Emacs
           ;; gave or took its rows; nothing dragged.
           ((and (equal (car now) (car was)) (not (equal (cadr now) (cadr was))))
            (setf (agent-workspace--app-sizes app) now))
           (t (agent-workspace--resized app frame))))))))

(defun agent-workspace--resized (app frame)
  "APP's FRAME resized, or a border dragged:
laid out again once it's over (see `agent-workspace--resized-h').  After
3 layouts in 3 seconds (each leading to another change: a loop) the
sizes are taken as they are."
  (let ((recent (seq-filter (lambda (time) (< (- (float-time) time) 3))
                            (agent-workspace--app-resizes app))))
    (setf (agent-workspace--app-resizes app) recent)
    (if (>= (length recent) 3)
        (setf (agent-workspace--app-sizes app) (agent-workspace--sizes-now frame))
      (agent-workspace--relayout-soon app frame))))

(defun agent-workspace--relayout-soon (app frame)
  "APP laid out again in FRAME 0.2 s after the last change.

APP laid out again in FRAME 0.2 s after the last change (each change
moves it: a drag's last move, a resize's last step), if it's still shown
there."
  (when (timerp (agent-workspace--app-relayout app))
    (cancel-timer (agent-workspace--app-relayout app)))
  (setf (agent-workspace--app-relayout app)
        (run-at-time 0.2 nil #'agent-workspace--relayout app frame)))

(defun agent-workspace--relayout (app frame)
  "APP laid out again in FRAME, if it's still shown there.

APP laid out again in FRAME, if it's still shown there (see
`agent-workspace--relayout-soon'); while the minibuffer is active, once it
isn't (tried again every half second)."
  (setf (agent-workspace--app-relayout app) nil)
  (when (and (frame-live-p frame) (agent-workspace--shown-p app))
    (if (active-minibuffer-window)
        (setf (agent-workspace--app-relayout app)
              (run-at-time 0.5 nil #'agent-workspace--relayout app frame))
      (push (float-time) (agent-workspace--app-resizes app))
      (with-selected-frame frame
        (agent-workspace-layout app)))))

;; Agent UI's own changes in an app's frame (its views fitted to what they
;; show): the app's own, no border dragged (laid out again for it, its
;; sizes changed by it at each change).
(defun agent-workspace--agent-ui-change (frame change)
  "CHANGE, Agent UI's own change of FRAME's windows.

CHANGE, Agent UI's own change of FRAME's windows
\(`agent-ui-pane-change-functions'): in an app's frame, the sizes it leaves
taken as laid out, if they were before, and the agents' views it laid
out again bare (`agent-workspace--views-bare')."
  (let* ((app (agent-workspace--app (frame-parameter frame 'agent-workspace)))
         (laid-out (and app (equal (agent-workspace--sizes-now frame) (agent-workspace--app-sizes app)))))
    (prog1 (funcall change)
      (when (and app (frame-live-p frame))
        (agent-workspace--views-bare (window-list frame 'nomini)))
      (when laid-out
        (setf (agent-workspace--app-sizes app) (agent-workspace--sizes-now frame))))))


(defun agent-workspace--resize-own (frame fun)
  "FUN called to resize FRAME's windows, the app's own change.

FUN called to resize FRAME's windows, the app's own change (the Activity
panel's compose line fitted to its text), not a border dragged: the sizes
it leaves taken as laid out, neither laid out again nor counted by
`agent-workspace--resized-h'.  Not called while the sizes aren't as laid out
\(a resize not seen yet: the layout after it does it)."
  (when-let* ((app (agent-workspace--app (frame-parameter frame 'agent-workspace)))
              ((equal (agent-workspace--sizes-now frame) (agent-workspace--app-sizes app))))
    (funcall fun)
    (setf (agent-workspace--app-sizes app) (agent-workspace--sizes-now frame))))


;; ====== THE CREW CHANGING ======

(defun agent-workspace--changed-h (agent what)
  "AGENT's WHAT changed:
its app drawn again, or laid out again (a new agent selected, but one
another agent made for one job, or scaling, or the command: you didn't
make it in the app; one gone, its session new in its open pane); not for
what it did (the minimap's).  While a session starts: once it's over
\(`agent-workspace--drawn-once').  In `agent-workspace-change-functions'."
  (when-let* (((not (eq what 'activity)))
              (app (agent-workspace--app (agent-workspace-agent-project agent))))
    (pcase what
      ((and 'created (guard (not (or agent-workspace--create-unseen
                                    (agent-workspace-once-maker-name agent)
                                    (agent-workspace-scaled-p agent)))))
       (agent-workspace--set-selected app agent)
       (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions (agent-workspace--app-project app)))
      ((or 'forgotten 'closed)
       (when (eq (agent-workspace--app-selected app) agent)
         (setf (agent-workspace--app-selected app) nil))
       (when (eq (agent-workspace--app-last app) agent)
         (setf (agent-workspace--app-last app) nil))
       (when (eq (agent-workspace--app-open app) agent)
         (setf (agent-workspace--app-open app) nil))))
    (if agent-workspace--changes-held
        (push (cons agent what) (cdr agent-workspace--changes-held))
      (agent-workspace--change-draw app agent what))
    ;; Its time's ticks (drawn just now: not again).
    (when (memq what '(state created forgotten issue hold))
      (agent-workspace--tick-schedule))))

(defun agent-workspace--retile-due-p (app agent what)
  "Non-nil if AGENT's WHAT having changed lays APP's stage out again.
Its session new: only in its open pane; folded, its bar stays where it is."
  (or (memq what '(created forgotten renamed))
      (and (eq what 'session) (eq (agent-workspace--app-open app) agent))
      (not (equal (agent-workspace--plan app) (agent-workspace--app-plan app)))))

(defun agent-workspace--change-draw (app agent what)
  "APP drawn again, or laid out again, AGENT's WHAT having changed."
  (when (and (not agent-workspace--closing) (agent-workspace--shown-p app))
    (with-selected-frame (agent-workspace--app-frame app)
      (cond ((eq what 'favourite)
             ;; The stage in its new order, every line's star (a crew's
             ;; first favourite: a blank before every other name).
             (agent-workspace--retile app)
             (agent-workspace--redraw app))
            ((agent-workspace--retile-due-p app agent what)
             (agent-workspace--retile app))
            ;; Its context's usage, its ⚠ held, an issue being given
            ;; it, its worktree long to make: on its own lines only.
            ((memq what '(usage held giving making)) (agent-workspace--redraw-lines app (list agent)))
            (t (agent-workspace--redraw app))))))

(defun agent-workspace--drawn-once (function)
  "Call FUNCTION, the apps drawn once for what changes in it: its value.
An agent's session started again changes its state, its buffer (gone, then
new) and its session: each laid the stage out again, every window of it
made anew.  In another's FUNCTION: drawn as that one ends."
  (if agent-workspace--changes-held
      (funcall function)
    (let ((held (list t)))
      (unwind-protect (let ((agent-workspace--changes-held held))
                        (funcall function))
        (agent-workspace--changes-draw (reverse (cdr held)))))))

(defun agent-workspace--changes-draw (changes)
  "Each app drawn once for CHANGES, (AGENT . WHAT) each, in order."
  (pcase-dolist (`(,project . ,changes)
                 (seq-group-by (lambda (change) (agent-workspace-agent-project (car change))) changes))
    (when-let* ((app (agent-workspace--app project))
                ((not agent-workspace--closing))
                ((agent-workspace--shown-p app)))
      (with-selected-frame (agent-workspace--app-frame app)
        (when (seq-some (lambda (change)
                          (or (eq (cdr change) 'favourite)
                              (agent-workspace--retile-due-p app (car change) (cdr change))))
                        changes)
          (agent-workspace--retile app))
        (agent-workspace--redraw app)))))


;; ====== THE TIMER ======

(defun agent-workspace--tick ()
  "The turns' times drawn again in the apps shown.

The turns' times drawn again in the apps shown (the lines of their
agents only whose line shows a time: `agent-workspace--redraw-lines'),
then the next tick timed."
  (setq agent-workspace--timer nil)
  (dolist (app (seq-filter #'agent-workspace--shown-p (hash-table-values agent-workspace--apps)))
    (when-let* ((working (seq-filter #'agent-workspace--tick-in
                                     (agent-workspace-agents (agent-workspace--app-project app)))))
      (agent-workspace--redraw-lines app working)
      ;; Its issue reader's holder, its turn's time.
      (when (fboundp 'agent-workspace--reader-holder-update)
        (agent-workspace--reader-holder-update (agent-workspace--app-project app)))))
  (agent-workspace--tick-schedule))

(defun agent-workspace--tick-in (agent &optional now)
  "Seconds from NOW until what AGENT's line shows of time changes, or nil.
Its turn's time, or while it's held or in its minute to look that of its
rest (`agent-workspace--time-since': by the second in its first minute,
then by the minute), and that minute's countdown, by the second.  NOW: a
`float-time', this moment's by default."
  (when-let* ((since (or (agent-workspace-agent-since agent) (agent-workspace--hold-since agent))))
    (let* ((now (or now (float-time)))
           (elapsed (max 0.0 (- now since)))
           (in (if (< elapsed 60)
                   (- 1 (- elapsed (ffloor elapsed)))
                 (- 60 (mod elapsed 60))))
           (left (and (eq (agent-workspace--hold-shown agent) 'look)
                      (- (agent-workspace--look-until agent) now))))
      ;; Its seconds left are rounded up: the next is shown as one is over.
      (if (and left (> left 0))
          (min in (let ((part (- left (ffloor left)))) (if (> part 0) part 1)))
        in))))

(defun agent-workspace--tick-next ()
  "Seconds until a time shown in an app changes (`agent-workspace--tick-in').
nil: no app shown with an agent whose line has one."
  (let ((now (float-time))
        next)
    (dolist (app (hash-table-values agent-workspace--apps))
      (when (agent-workspace--shown-p app)
        (dolist (agent (agent-workspace-agents (agent-workspace--app-project app)))
          (when-let* ((in (agent-workspace--tick-in agent now)))
            (setq next (min (or next in) in))))))
    (and next (max next 0.05))))

(defun agent-workspace--tick-schedule ()
  "The next tick timed (`agent-workspace--tick-next'), the one before dropped;
none while no app is shown with an agent whose line has a time."
  (when (timerp agent-workspace--timer)
    (cancel-timer agent-workspace--timer))
  (setq agent-workspace--timer
        (when-let* ((next (agent-workspace--tick-next)))
          (run-at-time next nil #'agent-workspace--tick))))

;; ====== THE TALLY, ELSEWHERE ======

(defcustom agent-workspace-mode-line-tally 'needs-you
  "What a crew's tally says in the mode line of a frame not showing it.

What a crew's tally says in the mode line of a frame not showing it (the
app, or its lanes under treemacs: app-sidebar.el): needs-you, its hands raised,
done and stuck (nothing when none); all, its working agents too; nil,
nothing.  A crew paused has a ⏸ before it, with nothing else to say too, and
in the frame showing it (but with nil)."
  :type '(choice (const :tag "What needs you" needs-you) (const :tag "All" all) (const :tag "Nothing" nil))
  :group 'agent-workspace)

(defvar agent-workspace-tally-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mode-line mouse-1] #'agent-workspace-tally-open)
    map)
  "Keys on a crew's tally in a mode line.")

(defvar agent-workspace--tallies-said (make-hash-table :test #'eq :weakness 'key)
  "Each app's crew's tally as the mode lines were last made again with it:
its frame's own made again as it's drawn, every frame's only when its
tally changed (`agent-workspace--tally-said').")

(defun agent-workspace--mode-line-tally-of (project)
  "PROJECT's crew's tally as a mode line elsewhere says it, or nil.
As `agent-workspace-mode-line-tally' says: \"!1 ✓1\" (needs-you), nil
with nothing to say or the option nil."
  (when agent-workspace-mode-line-tally
    (agent-workspace-tally (agent-workspace-agents project)
                           (and (eq agent-workspace-mode-line-tally 'needs-you) '(hand done stuck)))))

(defun agent-workspace--tally-said (app)
  "Every frame's mode lines made again if APP's crew's tally changed:
the frames not showing its app say it (`agent-workspace--tally-mode-line').
Not at each change of an agent: that would make every one again."
  (let ((tally (agent-workspace--mode-line-tally-of (agent-workspace--app-project app))))
    (unless (equal tally (gethash app agent-workspace--tallies-said 'none))
      (puthash app tally agent-workspace--tallies-said)
      (force-mode-line-update t))))

(defun agent-workspace--tally-mode-line ()
  "Each open crew's tally (as `agent-workspace-mode-line-tally' says)
but the one this frame shows (its app, its lanes under treemacs): a
click opens it.  A crew paused, its ⏸ before it, in this frame's too.
Several crews counted: each named.  A % in it (its project's name)
doubled, as itself: the mode line's text."
  (when agent-workspace-mode-line-tally
    (let ((shown (list (frame-parameter nil 'agent-workspace) (frame-parameter nil 'agent-workspace-sidebar)))
          (crews nil)
          (several nil))
      (dolist (app (hash-table-values agent-workspace--apps))
        (let* ((project (agent-workspace--app-project app))
               (here (member (agent-workspace--root project)
                             (mapcar (lambda (p) (and p (agent-workspace--root p))) shown)))
               (says (delq nil (list (agent-workspace--pause-mark project)
                                     (and (not here) (agent-workspace--mode-line-tally-of project))))))
          (when says
            (push (cons project (string-join says " ")) crews))))
      (setq several (cdr crews))
      (agent-workspace--percent-escaped
       (mapconcat (pcase-lambda (`(,project . ,tally))
                    (propertize (concat " " (if several
                                                (concat (file-name-nondirectory (directory-file-name project)) " ")
                                              "")
                                        tally " ")
                                'agent-workspace-project project
                                'local-map agent-workspace-tally-map 'mouse-face 'mode-line-highlight
                                'help-echo (concat (agent-workspace-workspace-name project)
                                                   ": click to go there"
                                                   (if-let* ((pause (agent-workspace-crew-pause-state project)))
                                                       (concat ".  " (agent-workspace--pause-hover pause))
                                                     ""))))
                  (nreverse crews) "")))))


(defun agent-workspace--open-project (project)
  "Open PROJECT's crew (`agent-workspace-open'), from a buffer of no agent:
the one current, another crew's session, would say its own."
  (with-temp-buffer
    (setq default-directory (file-name-as-directory project))
    (agent-workspace-open)))

(defun agent-workspace-tally-open (event)
  "Open the crew whose tally was clicked (EVENT)."
  (interactive "e")
  (let* ((posn (event-start event))
         (text (posn-string posn))
         (project (and text (get-text-property (cdr text) 'agent-workspace-project (car text)))))
    (when project
      (agent-workspace--open-project project))))

;; ====== SELECTING ======

(defun agent-workspace--set-selected (app agent)
  "AGENT selected in APP, its pane the open one.
The agent selected before it, another, APP's last: M-\\=` goes back to it."
  (when-let* ((before (agent-workspace--app-selected app))
              ((not (eq before agent))))
    (setf (agent-workspace--app-last app) before))
  (agent-workspace--fold-panels app)
  (setf (agent-workspace--app-selected app) agent
        (agent-workspace--app-open app) agent))

(defun agent-workspace-select (agent &optional go)
  "Select AGENT in its app:
its pane opens, the others fold, the issue list's cursor on its issue;
done, it's seen.  GO: the cursor in its pane.
Its role files checked once (`agent-workspace--roles-checked')."
  (let ((agent-workspace--roles-checked (or agent-workspace--roles-checked t)))
    (when-let* ((app (agent-workspace--app (agent-workspace-agent-project agent))))
      (agent-workspace--set-selected app agent)
      (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions (agent-workspace--app-project app))
      (agent-workspace-seen agent)
      (agent-workspace--issues-goto-agent agent)
      (when (agent-workspace--shown-p app)
        (with-selected-frame (agent-workspace--app-frame app)
          (agent-workspace--retile app)
          (agent-workspace--redraw app)
          (when go
            (when-let* ((window (or (get-buffer-window (agent-workspace-agent-buffer agent))
                                    (get-buffer-window (agent-workspace--bar-buffer agent)))))
              (select-window window))))))))

(defun agent-workspace--select-in-panel (agent)
  "AGENT selected from the Activity panel's compose line: who it writes to.
The panel open on the stage or full size (the compose line in it): it
stays so, AGENT selected without its pane opening, the issue list's
cursor on its issue.  Else as `agent-workspace-select': its pane opens.
Its role files checked once (`agent-workspace--roles-checked')."
  (let ((agent-workspace--roles-checked (or agent-workspace--roles-checked t))
        (app (agent-workspace--app (agent-workspace-agent-project agent))))
    (if (not (and app (or (agent-workspace--activity-pane-open-p app)
                          (eq (agent-workspace--app-view app) 'activity))))
        (agent-workspace-select agent)
      (when-let* ((before (agent-workspace--app-selected app))
                  ((not (eq before agent))))
        (setf (agent-workspace--app-last app) before))
      (setf (agent-workspace--app-selected app) agent)
      (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions
                                 (agent-workspace--app-project app))
      (agent-workspace-seen agent)
      (agent-workspace--issues-goto-agent agent)
      (when (agent-workspace--shown-p app)
        (agent-workspace--redraw app)))))

(defun agent-workspace--select-from-anywhere (agent)
  "Select AGENT (a click on its name in a file's mode line):
its crew's app opened, its pane open, the cursor in it."
  (agent-workspace--open-project (agent-workspace-agent-project agent))
  (agent-workspace-select agent t))


(defun agent-workspace--side-agent (buffer)
  "The agent whose canvas or panel BUFFER is, or nil."
  (or (agent-workspace--canvas-agent buffer)
      (and (fboundp 'agent-workspace--panel-agent) (agent-workspace--panel-agent buffer))))

(defun agent-workspace--window-agent (window)
  "The agent whose line, pane or Agent UI view WINDOW shows, or nil."
  (when (window-live-p window)
    (or (with-current-buffer (window-buffer window)
          (or agent-workspace--bar-of (agent-workspace-buffer-agent)))
        (and (fboundp 'agent-ui-pane-window-session)
             (when-let* ((session (agent-ui-pane-window-session window)))
               (agent-workspace-buffer-agent session))))))

(defun agent-workspace--current ()
  "The agent the command is about:
the bar's, the pane's, the issue's, the minimap's lane's or the branch's
at point, the canvas's or panel's, else the selected one.  On the
pulse's, the flow's, the monitors' or the Activity panel's bar, the pane
of one of the first three, an extension's pane or its bar, or the
coordinator's lane, a user error: it isn't an agent."
  (or (buffer-local-value 'agent-workspace--bar-of (current-buffer))
      (and agent-workspace--pulse-of
           (user-error "The pulse isn't an agent: that key acts on an agent's bar or pane"))
      (and agent-workspace--flow-pane-of
           (user-error "The flow isn't an agent: that key acts on an agent's bar or pane"))
      (and agent-workspace--monitors-of
           (user-error "The monitors' bar isn't an agent: that key acts on an agent's bar or pane"))
      (and agent-workspace--extra-of
           (user-error "%s isn't an agent: that key acts on an agent's bar or pane"
                       (plist-get (alist-get agent-workspace--extra-name agent-workspace--extra-panes) :title)))
      (and agent-workspace--activity-pane-of
           (user-error "The Activity panel isn't an agent: that key acts on an agent's bar or pane"))
      (agent-workspace-buffer-agent)
      (get-text-property (point) 'agent-workspace-minimap-agent)
      ;; Not the selected one: its loop turned off, say, by L there.
      (and (get-text-property (point) 'agent-workspace-minimap-coordinator)
           (user-error "The coordinator isn't an agent: that key acts on an agent's lane, bar or pane"))
      (and (fboundp 'agent-workspace--issues-agent-at) (agent-workspace--issues-agent-at))
      (and (fboundp 'agent-workspace--branches-agent-at) (agent-workspace--branches-agent-at))
      (agent-workspace--side-agent (current-buffer))
      (when-let* ((app (agent-workspace--here)))
        (agent-workspace--app-selected app))
      (user-error "No agent here")))

(defun agent-workspace--step (n)
  "The agent N after the current one, in the stage's order (wrapping).
Its pulse (:pulse), its flow (:flow), its monitors' bar (:monitors), its
extensions' panes (their names) and its Activity panel (:activity), last,
among them, when they're on: from them, or to them."
  (let* ((root (or agent-workspace--pulse-of agent-workspace--flow-pane-of agent-workspace--monitors-of
                   agent-workspace--extra-of agent-workspace--activity-pane-of))
         (agent (unless root (agent-workspace--current)))
         (project (or root (agent-workspace-agent-project agent)))
         (stops (append (agent-workspace--stage-ordered project)
                        (and (agent-workspace--pulse-on-p project) (list :pulse))
                        (and (agent-workspace--flow-pane-on-p project) (list :flow))
                        (and (agent-workspace--monitors-on-p project) (list :monitors))
                        (agent-workspace--extra-on project)
                        (and (agent-workspace--activity-pane-on-p project) (list :activity))))
         (i (or (cl-position (or agent
                                 (cond (agent-workspace--pulse-of :pulse)
                                       (agent-workspace--flow-pane-of :flow)
                                       (agent-workspace--monitors-of :monitors)
                                       (agent-workspace--extra-of agent-workspace--extra-name)
                                       (t :activity)))
                             stops)
                0)))
    (nth (mod (+ i n) (length stops)) stops)))

(defun agent-workspace--select-stop (stop project)
  "STOP on PROJECT's stage selected, the cursor in its pane:
an agent, :pulse, :flow, :monitors, an extension's pane's name or
:activity (its pane opened)."
  (pcase stop
    (:pulse (agent-workspace--pulse-open (agent-workspace--app project) t))
    (:flow (agent-workspace--flow-pane-open (agent-workspace--app project) t))
    (:monitors (agent-workspace--monitors-open (agent-workspace--app project) t))
    (:activity (agent-workspace--activity-pane-open (agent-workspace--app project) t))
    ((pred symbolp) (agent-workspace--extra-open (agent-workspace--app project) stop t))
    (_ (agent-workspace-select stop t))))

;; ====== THE COMMANDS ======

(defun agent-workspace-next (&optional n)
  "The next agent (N: that many) selected, the cursor in its pane.
The pulse, the flow, the monitors' bar, the extensions' and the Activity
panel after the last (j on the bars)."
  (interactive "p")
  (let ((project (or agent-workspace--pulse-of agent-workspace--flow-pane-of agent-workspace--monitors-of
                     agent-workspace--extra-of agent-workspace--activity-pane-of
                     (agent-workspace-agent-project (agent-workspace--current)))))
    (agent-workspace--select-stop (agent-workspace--step (or n 1)) project)))

(defun agent-workspace-previous (&optional n)
  "The previous agent (N: that many back) selected, the cursor in its pane.
The Activity panel, the extensions' bars, the monitors', the flow and the
pulse before the first (k on the bars)."
  (interactive "p")
  (agent-workspace-next (- (or n 1))))

(defun agent-workspace-stage-next (&optional n)
  "The agent after the selected one on the stage selected (N: that many).
In its bars' order, wrapping, the cursor in its pane: M-] anywhere in the
app, an agent's session too.  None selected: the first."
  (interactive "p")
  (let* ((n (or n 1))
         (app (agent-workspace--here-or-error))
         (agents (or (agent-workspace--stage-ordered (agent-workspace--app-project app))
                     (user-error "No agent on the stage: c makes one")))
         (i (or (cl-position (agent-workspace--app-selected app) agents)
                (if (< n 0) 0 -1))))
    (agent-workspace-select (nth (mod (+ i n) (length agents)) agents) t)))

(defun agent-workspace-stage-previous (&optional n)
  "The agent before the selected one on the stage selected (N: that many back).
See `agent-workspace-stage-next': M-[.  None selected: the last."
  (interactive "p")
  (agent-workspace-stage-next (- (or n 1))))

(defun agent-workspace-last ()
  "The agent selected before the selected one, selected again.
The cursor in its pane; again, back: the two looked at last, in turn.
M-\\=` anywhere in the app, an agent's session too."
  (interactive)
  (let ((app (agent-workspace--here-or-error)))
    (if-let* ((last (agent-workspace--app-last app))
              ((memq last (agent-workspace-agents (agent-workspace--app-project app)))))
        (agent-workspace-select last t)
      (message "No agent selected before this one"))))

(defun agent-workspace-go ()
  "The agent here selected, the cursor in its pane.
On the pulse's, the flow's, the monitors', an extension's or the Activity
panel's bar, its pane."
  (interactive)
  (cond (agent-workspace--pulse-of
         (agent-workspace--pulse-open (agent-workspace--app agent-workspace--pulse-of) t))
        (agent-workspace--flow-pane-of
         (agent-workspace--flow-pane-open (agent-workspace--app agent-workspace--flow-pane-of) t))
        (agent-workspace--monitors-of
         (agent-workspace--monitors-open (agent-workspace--app agent-workspace--monitors-of) t))
        (agent-workspace--extra-of
         (agent-workspace--extra-open (agent-workspace--app agent-workspace--extra-of) agent-workspace--extra-name t))
        (agent-workspace--activity-pane-of
         (agent-workspace--activity-pane-open (agent-workspace--app agent-workspace--activity-pane-of) t))
        (t (agent-workspace-select (agent-workspace--current) t))))

(defun agent-workspace-toggle ()
  "Open the agent's pane (it's selected), or fold it (every pane folded).
On the pulse's, the flow's, the monitors', an extension's or the Activity
panel's bar, its pane."
  (interactive)
  (cond (agent-workspace--pulse-of
         (agent-workspace--pulse-toggle (agent-workspace--app agent-workspace--pulse-of)))
        (agent-workspace--flow-pane-of
         (agent-workspace--flow-pane-toggle (agent-workspace--app agent-workspace--flow-pane-of)))
        (agent-workspace--monitors-of
         (agent-workspace--monitors-toggle (agent-workspace--app agent-workspace--monitors-of)))
        (agent-workspace--extra-of
         (agent-workspace--extra-toggle (agent-workspace--app agent-workspace--extra-of) agent-workspace--extra-name))
        (agent-workspace--activity-pane-of
         (agent-workspace--activity-pane-toggle (agent-workspace--app agent-workspace--activity-pane-of)))
        (t (agent-workspace--toggle-agent (agent-workspace--current)))))

(defun agent-workspace--toggle-agent (agent)
  "AGENT's pane opened (it's selected), or folded (every pane folded)."
  (let ((app (agent-workspace--app (agent-workspace-agent-project agent))))
    (if (eq (agent-workspace--app-open app) agent)
        (progn (setf (agent-workspace--app-open app) nil)
               (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions (agent-workspace--app-project app))
               (agent-workspace--retile app)
               (when-let* ((window (get-buffer-window (agent-workspace--bar-buffer agent))))
                 (select-window window)))
      (agent-workspace-select agent (not (derived-mode-p 'agent-workspace-issues-mode))))))

(defun agent-workspace-line-click (event)
  "A click (EVENT) on an agent's line (a bar, a header line):
it's selected, the cursor in its pane.  On the pulse's, the flow's, the
monitors', an extension's or the Activity panel's (its bar, its feed's
header), its pane."
  (interactive "e")
  (let* ((window (posn-window (event-start event)))
         (buffer (and (window-live-p window) (window-buffer window)))
         (pulse-of (and buffer (buffer-local-value 'agent-workspace--pulse-of buffer)))
         (flow-of (and buffer (buffer-local-value 'agent-workspace--flow-pane-of buffer)))
         (monitors-of (and buffer (buffer-local-value 'agent-workspace--monitors-of buffer)))
         (extra-of (and buffer (buffer-local-value 'agent-workspace--extra-of buffer)))
         (activity-of (and buffer (or (buffer-local-value 'agent-workspace--activity-pane-of buffer)
                                      (and (eq (buffer-local-value 'major-mode buffer) 'agent-workspace-room-mode)
                                           (buffer-local-value 'agent-workspace--room-project buffer))))))
    (cond (pulse-of (agent-workspace--pulse-open (agent-workspace--app pulse-of) t))
          (flow-of (agent-workspace--flow-pane-open (agent-workspace--app flow-of) t))
          (monitors-of (agent-workspace--monitors-open (agent-workspace--app monitors-of) t))
          (extra-of (agent-workspace--extra-open (agent-workspace--app extra-of)
                                                 (buffer-local-value 'agent-workspace--extra-name buffer) t))
          (activity-of (agent-workspace--activity-pane-open (agent-workspace--app activity-of) t))
          (t (when-let* ((agent (agent-workspace--window-agent window)))
               (agent-workspace-select agent t))))))

(defun agent-workspace-line-menu (event)
  "A right click (EVENT) on an agent's line: its actions, as a menu."
  (interactive "e")
  (let* ((window (posn-window (event-start event)))
         (agent (agent-workspace--window-agent window))
         (choice (and agent
                      (x-popup-menu
                       event
                       (list (agent-workspace-agent-name agent)
                             (cons ""
                                   '(("Interrupt" . agent-workspace-interrupt-here)
                                     ("Sleep or wake" . agent-workspace-sleep-here)
                                     ("Loop on or off" . agent-workspace-loop-here)
                                     ("Favourite or not" . agent-workspace-favourite-here)
                                     ("Pinned or not" . agent-workspace-pin-here)
                                     ("Held or not" . agent-workspace-hold-here)
                                     ("Restart fresh" . agent-workspace-restart-here)
                                     ("Kill (gone home)" . agent-workspace-kill-here)
                                     ("Forget (out of the crew)..." . agent-workspace-forget-here)
                                     ("Edit..." . agent-workspace-edit)
                                     ("Its branch's changes" . agent-workspace-review-here)
                                     ("Merge its branch" . agent-workspace-merge-here)
                                     ("Its issue" . agent-workspace-issue-here))))))))
    (when choice
      (with-current-buffer (window-buffer window)
        (call-interactively choice)))))

(defun agent-workspace-interrupt-here ()
  "Interrupt the agent's turn."
  (interactive)
  (let ((agent (agent-workspace--current)))
    (if (not (memq (agent-workspace-agent-state agent) '(working hand)))
        (message "%s isn't working" (agent-workspace-agent-name agent))
      (agent-workspace-interrupt agent))))

(defun agent-workspace-kill-here ()
  "Kill the agent's session: it's gone home (r brings it back)."
  (interactive)
  (let ((agent (agent-workspace--current)))
    (when (y-or-n-p (format "Send %s home (its session ends)? " (agent-workspace-agent-name agent)))
      (agent-workspace-kill agent))))

(defun agent-workspace-forget-here ()
  "X: forget the agent, out of the crew (asked first):
its session ends, the issue you gave it goes back, its worktree and
branch are removed when they hold nothing, else you're shown what they
hold and asked (`agent-workspace-forget').  The next agent selected."
  (interactive)
  (let* ((agent (agent-workspace--current))
         (name (agent-workspace-agent-name agent))
         (agents (agent-workspace--stage-ordered (agent-workspace-agent-project agent)))
         (next (or (cadr (memq agent agents)) (car (remq agent agents))))
         (go (not (derived-mode-p 'agent-workspace-issues-mode))))
    (when (y-or-n-p (pcase (agent-workspace-agent-state agent)
                      ('working (format "%s is working: forget it anyway (out of the crew)? " name))
                      ('hand (format "%s has its hand raised: forget it anyway (out of the crew)? " name))
                      (_ (format "Forget %s (out of the crew)? " name))))
      (agent-workspace-coordinator-remove agent :asked t)
      (when next
        (agent-workspace-select next go))
      (message "%s left the crew" name))))

(defun agent-workspace-restart-here ()
  "Restart the agent, with a fresh session."
  (interactive)
  (agent-workspace-restart (agent-workspace--current)))

(defun agent-workspace-sleep-here ()
  "Put the agent to sleep, or wake it (asleep or gone home)."
  (interactive)
  (let ((agent (agent-workspace--current)))
    (if (memq (agent-workspace-agent-state agent) '(asleep home))
        (agent-workspace-wake agent)
      (agent-workspace-sleep agent))))

(defun agent-workspace-review-here ()
  "The agent's branch's changes (magit), where you came from.

The agent's branch's changes (magit), where you came from (the app
left, the crew going on): the one it's on, or which of its holding work
you choose (`agent-workspace-read-branch')."
  (interactive)
  (let* ((agent (agent-workspace--current))
         (branch (agent-workspace-read-branch agent "Review %s's branch: ")))
    (when (agent-workspace-frame-p) (agent-workspace-leave t))
    (agent-workspace-review agent branch)))

(defun agent-workspace-merge-here ()
  "Merge the agent's branch into your checkout:
the one it's on, or which of its holding work you choose
\(`agent-workspace-read-branch')."
  (interactive)
  (let ((agent (agent-workspace--current)))
    (agent-workspace-merge agent (agent-workspace-read-branch agent "Merge %s's branch: "))))

(defun agent-workspace-issue-here ()
  "The issue the agent works on."
  (interactive)
  (let ((agent (agent-workspace--current)))
    (if-let* ((issue (agent-workspace-agent-issue agent)))
        (if agent-workspace-open-issue-function
            (funcall agent-workspace-open-issue-function issue (agent-workspace-agent-project agent))
          (message "%s: %s" issue (or (agent-workspace-agent-issue-title agent) "")))
      (message "%s has no issue" (agent-workspace-agent-name agent)))))

(defun agent-workspace--tabs-or-error (agent)
  "AGENT's tabs (its canvas, its panels), or a user error: it has none."
  (or (agent-workspace-agent-tabs agent)
      (user-error "%s shows nothing: its canvas is empty, it has no panel" (agent-workspace-agent-name agent))))

(defun agent-workspace--app-shown (agent)
  "AGENT's crew's app, shown (opened if it isn't)."
  (let ((app (agent-workspace--app (agent-workspace-agent-project agent))))
    (if (and app (agent-workspace--shown-p app))
        app
      (agent-workspace--open-project (agent-workspace-agent-project agent)))))

(defun agent-workspace--side-show (agent &optional view)
  "AGENT's Agent UI, its pane open (its crew's app opened if it isn't shown).

AGENT's Agent UI, its pane open (its crew's app opened if it isn't
shown), the cursor in VIEW's window (else its first view's).  Its pane open
already, its views shown: not laid out again (they'd move under the cursor
going through them)."
  (let ((app (agent-workspace--app-shown agent)))
    (unless (and app (eq (agent-workspace--app-open app) agent) (agent-workspace--views-windows agent))
      (agent-workspace-select agent)))
  (when-let* ((window (or (and view (seq-find (lambda (window) (eq (window-buffer window) view))
                                              (agent-workspace--views-windows agent)))
                          (agent-workspace--views-window agent))))
    (select-window window)))

(defun agent-workspace-panels-here ()
  "The agent's Agent UI (its canvases and panels), in its pane (opened):
the cursor in its first view; in one already, in the next (the first
after the last)."
  (interactive)
  (let* ((agent (agent-workspace--current))
         (_ (agent-workspace--tabs-or-error agent))
         (windows (agent-workspace--views-windows agent))
         (here (memq (selected-window) windows)))
    (agent-workspace--side-show
     agent (and here (window-buffer (or (cadr here) (car windows)))))))

(defun agent-workspace-full-here ()
  "The agent's Agent UI full size, taking its pane's whole room.

The agent's Agent UI full size, taking its pane's whole room (its session
keeping its last lines), the cursor in it; full size already: back to its
share.  On the Activity panel's bar, the panel full size
\(`agent-workspace-activity-pane-full')."
  (interactive)
  (if agent-workspace--activity-pane-of
      (agent-workspace-activity-pane-full)
    (let* ((agent (agent-workspace--current))
           (app (progn (agent-workspace--tabs-or-error agent)
                       (agent-workspace--app-shown agent))))
      (setf (agent-workspace--app-full app)
            (unless (and (eq (agent-workspace--app-full app) agent)
                         (eq (agent-workspace--app-open app) agent))
              agent))
      ;; Its pane made again, its Agent UI at its new height.
      (when (eq (agent-workspace--app-open app) agent)
        (with-selected-frame (agent-workspace--app-frame app)
          (agent-workspace--retile app)))
      (agent-workspace--side-show agent))))

(defun agent-workspace--session-shown (agent)
  "AGENT's pane back to its session's share if its Agent UI was full size:
what it asks is there."
  (when-let* ((app (agent-workspace--app (agent-workspace-agent-project agent))))
    (when (eq (agent-workspace--app-full app) agent)
      (setf (agent-workspace--app-full app) nil))))

(defun agent-workspace-new-here (&optional more)
  "Make a new agent in this crew (MORE: its model, mode and colour too).

Make a new agent in this crew (MORE, a prefix argument: its model, mode
and colour too), or the agents a crew file has that it lacks.  On a ready
issue: an agent for it, its role offered first, the issue claimed for it
and its first message (no crews); on any other (in progress, blocked,
done): a plain one."
  (interactive "P")
  (let* ((app (agent-workspace--here-or-error))
         (default-directory (agent-workspace--app-project app))
         (issue (and (derived-mode-p 'agent-workspace-issues-mode)
                     (let ((issue (get-text-property (point) 'agent-workspace-issue)))
                       (and (eq (plist-get issue :status) 'ready) issue)))))
    (agent-workspace-new more
                         (or (plist-get issue :role)
                             ;; Not the heading of those the coordinator does.
                             (let ((role (get-text-property (point) 'agent-workspace-role)))
                               (and (stringp role) role)))
                         (plist-get issue :id) (plist-get issue :title) (plist-get issue :type))))

(defun agent-workspace-add-flow-here ()
  "Add a starter flow to this crew's project (`agent-workspace-add-flow')."
  (interactive)
  (let ((default-directory (agent-workspace--app-project (agent-workspace--here-or-error))))
    (call-interactively #'agent-workspace-add-flow)))

(defun agent-workspace--session-efforts (agent)
  "The effort levels AGENT's running session offers: (\"low\" \"high\").
nil if it doesn't run or is starting still, or offers none, or several
such options."
  (and (agent-workspace-live-p agent)
       (agent-workspace--session-values agent "thought_level")))

(defun agent-workspace--read-effort (agent)
  "AGENT's own effort, read: a level its session offers, else one you type.
nil: its role's, which has none; \"inherit\", chosen over its role's: its
agent's default."
  (let* ((role (agent-workspace-role agent))
         (default (or (plist-get role :effort) "inherit"))
         (levels (agent-workspace--session-efforts agent))
         (effort (completing-read (format "Effort (%s's: %s): " (plist-get role :name) default)
                                  (cons "inherit" levels) nil (and levels t) nil nil default)))
    (cond ((not (equal effort "inherit")) effort)
          ((plist-get role :effort) "inherit"))))

(defun agent-workspace--edit-kind (agent kind model)
  "Make AGENT one of KIND, on MODEL, once you agree to its session's restart.
None running: at once.  A user error, nothing asked, while it works."
  (agent-workspace--check-changes agent "kind")
  (when (or (not (agent-workspace-live-p agent))
            (y-or-n-p (format "Restart %s as a %s agent on %s, in a fresh session? "
                              (agent-workspace-agent-name agent) kind model)))
    (agent-workspace-set-kind agent kind model)))

(defun agent-workspace-edit ()
  "Change the agent: its name, colour, role, permission mode, model or effort.
A model of another kind of agent makes it one of that kind.  A worker's
name or colour only: the others come with its issue."
  (interactive)
  (let* ((agent (agent-workspace--current))
         (name (agent-workspace-agent-name agent))
         (project (agent-workspace-agent-project agent))
         (role (agent-workspace-agent-role agent))
         (kind (agent-workspace-agent-kind agent))
         (what (completing-read (format "Change %s's: " name) '("name" "colour" "role" "mode" "model" "effort")
                                nil t)))
    (when (and (member what '("role" "mode" "model" "effort")) (agent-workspace-worker-p agent))
      (user-error "%s is a worker: its %s comes with its issue" name what))
    (pcase what
      ("name" (agent-workspace-rename agent (read-string (format "Rename %s to: " name))))
      ("colour" (agent-workspace-recolour
                 agent (completing-read "Colour: " agent-workspace-colours nil t nil nil
                                        (agent-workspace-agent-colour agent))))
      ("role"
       (agent-workspace-set-role agent (agent-workspace-read-role project role)))
      ("mode"
       (setf (agent-workspace-agent-mode agent) (agent-workspace--read-mode project role kind))
       (agent-workspace--edited agent))
      ("model"
       (pcase-let ((`(,its . ,model) (agent-workspace--read-model project role kind)))
         (if (not (eq its kind))
             (agent-workspace--edit-kind agent its model)
           (setf (agent-workspace-agent-model agent) model)
           (agent-workspace--edited agent))))
      ("effort"
       (setf (agent-workspace-agent-effort agent) (agent-workspace--read-effort agent))
       (agent-workspace--edited agent)))))

(defun agent-workspace--edited (agent)
  "AGENT's mode, model or effort changed: said, and its restart offered."
  (agent-workspace--changed agent 'settings)
  (when (and (agent-workspace-live-p agent)
             (y-or-n-p (format "Restart %s for it to take effect? " (agent-workspace-agent-name agent))))
    (agent-workspace-restart agent)))

(defun agent-workspace-jump ()
  "The agent whose name starts with the letter typed, selected."
  (interactive)
  (let* ((app (agent-workspace--here-or-error))
         (c (downcase (read-char "Agent's initial: ")))
         (agent (seq-find (lambda (agent) (eq (aref (agent-workspace-agent-name agent) 0) c))
                          (agent-workspace--stage-ordered (agent-workspace--app-project app)))))
    (if agent
        (agent-workspace-select agent (not (derived-mode-p 'agent-workspace-issues-mode)))
      (message "No agent's name starts with %c" c))))

(defun agent-workspace-next-hand ()
  "The next raised hand, across the crew:
its agent selected, the cursor on what it asks."
  (interactive)
  (let* ((app (agent-workspace--here-or-error))
         (agents (agent-workspace--stage-ordered (agent-workspace--app-project app)))
         (from (1+ (or (cl-position (agent-workspace--app-selected app) agents) -1)))
         (agent (seq-find (lambda (agent) (eq (agent-workspace-agent-state agent) 'hand))
                          (append (nthcdr from agents) (seq-take agents from)))))
    (if (not agent)
        (message "No hand raised")
      (agent-workspace--go-to-hand agent)
      (message "%s %s" (agent-workspace-agent-name agent) (agent-workspace-state-text agent)))))


;; THE KEYS (?)
;; ? opens a menu of the keys of the view it's pressed in (the bars, the
;; issues, the issue reader, the minimap, the Activity panel's feed, the
;; branches, the inbox, the pulse, the monitors, an extension's pane: its
;; own map's),
;; grouped: the view's own, then the app's it has and doesn't bind to
;; something else (app-menu.el), those of everywhere in the app with them
;; (M-], M-[, M-`, M-*).  The keys are read from the view's map, so a
;; key bound elsewhere shows, and one a view lacks isn't listed; each
;; command once, its keys joined (j/k), named as below.  What's off stays
;; out: P and E without the inbox, T while agents don't talk.
(defconst agent-workspace--help-labels
  '(("Here"
     ((agent-workspace-next agent-workspace-previous) . "next / previous agent")
     (agent-workspace-go . "its pane")
     (agent-workspace-toggle . "open / fold")
     ((agent-workspace-issue-next agent-workspace-issue-previous) . "next / previous issue")
     (agent-workspace-issue-open . "read the issue")
     (agent-workspace-issue-fold . "fold / open a section")
     (agent-workspace-issue-give . "give it to an agent")
     (agent-workspace-issues-refresh . "refresh")
     ((agent-workspace-reader-next agent-workspace-reader-previous) . "next / previous issue")
     ((agent-workspace-reader-back agent-workspace-reader-forward) . "back / forward through the links")
     (agent-workspace-reader-follow . "follow the link (on a heading, fold)")
     (agent-workspace-reader-fold . "fold / open a section")
     (agent-workspace-reader-comment . "comment on it")
     (agent-workspace-reader-give . "give it to an agent")
     (agent-workspace-reader-ask . "ask the lead about it")
     (agent-workspace-reader-edit . "edit it")
     (agent-workspace-reader-review . "its branch's changes")
     (agent-workspace-reader-refresh . "refresh")
     (agent-workspace-reader-move . "below the list / in the stage's place")
     (agent-workspace-reader-quit . "close it")
     (agent-workspace-pulse-refresh . "read it again")
     (agent-workspace-flow-visit . "read the issue / unfold or fold the box / the row's agent")
     (agent-workspace-flow-chain . "the issues its work came from and led to")
     (agent-workspace-flow-follow . "move it on from a step of yours")
     (agent-workspace-flow-stop . "stop its merge or its command")
     (agent-workspace-flow-refresh . "read it again")
     (agent-workspace-monitors-visit . "the monitor's file")
     (agent-workspace-monitors-fire . "fire it now")
     (agent-workspace-monitors-pause . "pause / resume it")
     (agent-workspace-monitors-refresh . "read them again")
     ((agent-workspace-minimap-next agent-workspace-minimap-previous) . "next / previous agent")
     (agent-workspace-minimap-select . "select its agent")
     (agent-workspace-minimap-open . "the file it's in")
     (agent-workspace-minimap-diff . "its changes (on a ⚠, both agents')")
     ((agent-workspace-branches-next agent-workspace-branches-previous) . "next / previous branch")
     (agent-workspace-branches-commits . "its commits")
     (agent-workspace-branches-review . "its changes")
     (agent-workspace-branches-merge . "merge it")
     (agent-workspace-branches-delete . "delete it")
     (agent-workspace-branches-refresh . "refresh")
     (agent-workspace-branches-quit . "the stage again")
     (agent-workspace-room-open . "its issue, or its agent's pane")
     (agent-workspace-room-filter . "filter: talk, activity, hands, an agent's...")
     (agent-workspace-room-compose . "write")
     (agent-workspace-activity-pane-full . "full size / the stage")
     (agent-workspace-room-fold . "fold a thread (else the panel)")
     (agent-workspace-room-stop . "stop a thread")
     (agent-workspace-inbox-view-send-now . "send it now")
     (agent-workspace-inbox-view-steer . "steer it into its agent's turn")
     (agent-workspace-inbox-view-drop . "drop it")
     (agent-workspace-inbox-view-source-off . "its source off")
     ((agent-workspace-inbox-view-up agent-workspace-inbox-view-down) . "move it up / down")
     (agent-workspace-inbox-view-quit . "the Activity panel again"))
    ("The agent"
     (agent-workspace-interrupt-here . "interrupt")
     (agent-workspace-restart-here . "restart")
     (agent-workspace-sleep-here . "sleep / wake")
     (agent-workspace-kill-here . "kill (gone home)")
     (agent-workspace-forget-here . "forget (out of the crew)")
     (agent-workspace-edit . "edit")
     (agent-workspace-review-here . "its changes")
     (agent-workspace-merge-here . "merge")
     (agent-workspace-issue-here . "its issue")
     (agent-workspace-loop-here . "loop")
     (agent-workspace-favourite-here . "favourite or not")
     (agent-workspace-pin-here . "pinned or not")
     (agent-workspace-hold-here . "hold it, its chat kept / release it")
     (agent-workspace-panels-here . "canvas, panels")
     (agent-workspace-full-here . "full size")
     (agent-workspace-talk . "talk to it in the Activity panel"))
    ("Hands"
     (agent-workspace-next-hand . "next hand")
     (agent-workspace-answer . "answer it"))
    ("The app"
     (agent-workspace-new-here . "new agent or crew")
     (agent-workspace-branches . "branches to merge")
     (agent-workspace-pulse-open . "the crew's pulse")
     (agent-workspace-view-stage . "the stage")
     (agent-workspace-minimap-toggle . "minimap")
     ((agent-workspace-stage-next agent-workspace-stage-previous) . "next / previous agent on the stage")
     (agent-workspace-last . "the agent selected before")
     (agent-workspace-favourite-next . "the next favourite")
     (agent-workspace-jump . "+ a letter: the agent with that initial")
     (agent-workspace-pause . "Pause: nothing new starts")
     (agent-workspace-pause-now . "Pause now: interrupts them too")
     (agent-workspace-resume . "Resume")
     (agent-workspace-inbox-pause . "pause events")
     (agent-workspace-inbox-view . "the events waiting")
     (agent-workspace-talk-cycle . "may agents talk")
     (agent-workspace-layout . "lay the app out again")
     (agent-workspace-crew-reload . "read crew.json again")
     (agent-workspace-add-flow-here . "add a starter flow")
     (agent-workspace-leave . "leave")
     (agent-workspace-quit . "close")))
  "?'s groups, in order: ((TITLE (COMMANDS . LABEL)...)...).
How ? names a command (or a pair: their keys joined), under TITLE: Here
the views' own commands, the others the app's (`agent-workspace-app-keys'),
? itself left out.")

(defun agent-workspace--help-labels-now ()
  "`agent-workspace--help-labels' with the extensions' panes' keys.
Under Here their own (:labels), under The app each one's :command."
  (mapcar (pcase-lambda (`(,title . ,labels))
            (append (list title) labels
                    (mapcan (pcase-lambda (`(,_ . ,pane))
                              (pcase title
                                ("Here" (copy-sequence (plist-get pane :labels)))
                                ("The app" (list (cons (plist-get pane :command) (plist-get pane :label))))))
                            (copy-sequence agent-workspace--extra-panes))))
          agent-workspace--help-labels))

(defun agent-workspace--help-off-p (command)
  "Non-nil if COMMAND is off here (see THE KEYS)."
  (pcase command
    ((or 'agent-workspace-inbox-pause 'agent-workspace-inbox-view)
     (not (or (bound-and-true-p agent-workspace-outside-events)
              (bound-and-true-p agent-workspace-agents-talk))))
    ('agent-workspace-talk-cycle (not (bound-and-true-p agent-workspace-agents-talk)))))

(defun agent-workspace--help-keys (command map)
  "COMMAND's keys in MAP that run it there, as typed:
evil's states' copies left out, and function keys where a plain one does
the same (<down> for j, <return> for RET)."
  (let* ((keys (seq-filter (lambda (key)
                             (and (eq (lookup-key map key) command)
                                  (not (and (symbolp (aref key 0))
                                            (string-suffix-p "-state" (symbol-name (aref key 0)))))))
                           (where-is-internal command map)))
         (plain (seq-filter (lambda (key) (seq-every-p #'integerp key)) keys)))
    (delete-dups
     (mapcar (lambda (key)
               ;; gr, not g r: letters typed one after the other.
               (if (and (> (length key) 1) (seq-every-p (lambda (event) (and (integerp event) (< 32 event 127))) key))
                   (concat key)
                 (key-description key)))
             ;; In the order they were bound.
             (reverse (or plain keys))))))

(defun agent-workspace--help-row (map commands label)
  "MAP's row for COMMANDS (a command, or a pair) and their LABEL:
\(KEYS LABEL), KEYS ((KEY . COMMAND)...), one command's keys (RET/l/o) or
a pair's first of each (j/k); nil if MAP lacks one, or it's off."
  (let ((commands (ensure-list commands)))
    (when-let* (((not (seq-some #'agent-workspace--help-off-p commands)))
                (keys (if (cdr commands)
                          (mapcar (lambda (command)
                                    (when-let* ((key (car (agent-workspace--help-keys command map))))
                                      (cons key command)))
                                  commands)
                        (mapcar (lambda (key) (cons key (car commands)))
                                (agent-workspace--help-keys (car commands) map))))
                ((seq-every-p #'identity keys)))
      (list keys label))))

(defun agent-workspace--help-groups (map)
  "MAP's keys, grouped as ? shows them: ((TITLE ROW...)...).
A ROW is (KEYS LABEL) (see `agent-workspace--help-row'); a group without
one left out.  In the issue list:
  ((\"Here\" (((\"j\" . NEXT) (\"k\" . PREVIOUS)) \"next / previous issue\")
           (((\"RET\" . OPEN) (\"l\" . OPEN) (\"o\" . OPEN))
            \"read the issue\")
           ...)
   (\"The agent\" (((\"i\" . INTERRUPT)) \"interrupt\") ...)
   ...)
NEXT `agent-workspace-issue-next', PREVIOUS
`agent-workspace-issue-previous', OPEN `agent-workspace-issue-open',
INTERRUPT `agent-workspace-interrupt-here'."
  (delq nil
        (mapcar (pcase-lambda (`(,title . ,labels))
                  (when-let* ((rows (delq nil (mapcar (pcase-lambda (`(,commands . ,label))
                                                        (agent-workspace--help-row map commands label))
                                                      labels))))
                    (cons title rows)))
                (agent-workspace--help-labels-now))))

(defun agent-workspace--help-map ()
  "The keymap of the view ? is pressed in, the app's everywhere keys with it.
Its major mode's, or an agent's session's prefix map; then
`agent-workspace-mode-map's (M-], M-[, M-\\=`, M-*: in a terminal, M-\\=`
and M-*)."
  (make-composed-keymap (delq nil (list (if (derived-mode-p 'agent-shell-mode)
                                            agent-workspace-session-map
                                          (current-local-map))
                                        agent-workspace-mode-map))))

(provide 'agent-workspace-app)

;;; agent-workspace-app.el ends here
