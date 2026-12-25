;;; agent-workspace-sidebar.el --- The crew under treemacs, once you have left the app  -*- lexical-binding: t; -*-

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

;; The crew under treemacs: its agents' lanes, once you've left the app.
;; Without treemacs: nothing.
;;
;; THE CREW UNDER TREEMACS
;; While treemacs is shown in a frame and the project it shows has a crew open
;; in this Emacs (the app left with q), a side window under treemacs's shows
;; the minimap as the app does (minimap.el's lanes' window): a lane an agent
;; (its avatar, role's icon and ↻ while it loops, its last minutes, │, its
;; state's glyph, where it is now: at treemacs's 35 columns no room for it,
;; more minutes in its place, it on hover), a conflict's line, padded; as wide
;; as treemacs (one column of side windows), cut to it; as tall as they are, at
;; most `agent-workspace-minimap-lines' lanes (then they scroll with the
;; wheel), whatever made it otherwise (treemacs shown again on a workspace
;; switch, split from it; a border dragged): sized again as its frame's windows
;; change, against treemacs's window (treemacs gives what it gains and takes
;; what it frees: another's window under it, a workflow's runs, keeps its
;; height).  Its header line its own: CREW · PROJECT, the tally at its right.
;; Never in the crew's own frame (the app has its minimap).  treemacs hidden,
;; or on a project without a crew: gone.  RET or a click on a lane: the app,
;; that agent selected; on its header: the app.
;;
;; Drawn again as the minimap is (as agents change, a few times a second at
;; most; once a minute while a lane has something), only while it's shown: no
;; timer otherwise.  Something changed while it wasn't (its windows another
;; workspace's): drawn when they're put back, not left as it was.  Whether
;; it's shown is worked out as a frame's windows change (nothing while no
;; crew is open) and as treemacs follows another project.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--app "agent-workspace-app")
(declare-function agent-workspace--at-right-first "agent-workspace-look")
(declare-function agent-workspace--at-right-room "agent-workspace-look")
(declare-function agent-workspace--fit "agent-workspace-look")
(declare-function agent-workspace--lanes "agent-workspace-minimap")
(declare-function agent-workspace--lanes-draw "agent-workspace-minimap")
(declare-function agent-workspace--lanes-size "agent-workspace-minimap")
(declare-function agent-workspace--minimap-busy-p "agent-workspace-minimap")
(declare-function agent-workspace--minimap-height "agent-workspace-minimap")
(declare-function agent-workspace--percent-escaped "agent-workspace-look")
(declare-function agent-workspace-tally "agent-workspace-look")
(declare-function agent-workspace--pause-text "agent-workspace-pause")
(declare-function agent-workspace--scaling-text "agent-workspace-scaling-act")
(defvar agent-workspace--apps)
(defvar agent-workspace--roles-checked)

(declare-function treemacs-get-local-window "ext:treemacs-scope")
(declare-function treemacs-current-workspace "ext:treemacs-scope")
(declare-function treemacs-workspace->projects "ext:treemacs-core-utils")
(declare-function treemacs-project->path "ext:treemacs-core-utils")

;; ====== VARIABLES ======

(defcustom agent-workspace-sidebar t
  "Non-nil: a crew's lanes under treemacs:
while treemacs shows its project (see THE CREW UNDER TREEMACS)."
  :type 'boolean
  :group 'agent-workspace)

(defvar agent-workspace-sidebar-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mouse-1] #'agent-workspace-sidebar-click)
    (define-key map [header-line mouse-1] #'agent-workspace-sidebar-click)
    map)
  "Keys under treemacs (RET: agent-workspace-keys.el).")

(defvar-local agent-workspace--sidebar-project nil
  "Under treemacs: the crew's project.")

(defvar agent-workspace--sidebar-timers (make-hash-table :test #'equal)
  "A project's lanes under treemacs: their redraw to come.")

(defvar agent-workspace--sidebar-stale (make-hash-table :test #'equal)
  "A project's lanes under treemacs changed while nothing showed them (t):
drawn as their window is put back (a workspace's windows restored).")

(defvar agent-workspace--sidebar-projects (make-hash-table :test #'equal)
  "A folder treemacs shows: its project's root, or :none (asked of git once).")

(define-derived-mode agent-workspace-sidebar-mode special-mode "Crew"
  "A crew's lanes under treemacs (see THE CREW UNDER TREEMACS)."
  (setq-local truncate-lines t
              mode-line-format nil
              tab-line-exclude t
              cursor-in-non-selected-windows nil
              header-line-format '(:eval (agent-workspace--sidebar-header))))

;; ====== ITS HEADER LINE ======

(defun agent-workspace--sidebar-header ()
  "The header line under treemacs: CREW · PROJECT, its tally at the right.
Its crew paused: that, in its project's place.  Its crew scaled: ⇅ and
its agents of their limit, after CREW or the pause; too narrow for it all,
the project's name is cut, then goes (the pause's own words, paused), then
the tally."
  (when agent-workspace--sidebar-project
    (let* ((root agent-workspace--sidebar-project)
           (pause (agent-workspace--pause-text root))
           (scaling (agent-workspace--scaling-text root))
           (crew (concat " " (propertize "CREW" 'face 'bold)))
           (dot (propertize " · " 'face 'shadow))
           (name (file-name-nondirectory (directory-file-name root)))
           (tally (concat (or (agent-workspace-tally (agent-workspace-agents root)) "") " "))
           (width (window-total-width)))
      (agent-workspace--percent-escaped
       (agent-workspace--at-right-first
        (cond ((and pause scaling)
               (let ((short (concat crew " " (agent-workspace--pause-text root nil t) "  " scaling)))
                 (list (cons (concat crew " " pause "  " scaling) tally)
                       (cons short tally)
                       (list short))))
              (pause (list (cons (concat crew " " pause) tally)))
              (scaling
               (let* ((scaled (concat crew " " scaling))
                      ;; A stub of its name under 4 columns says nothing.
                      (room (max 4 (- (agent-workspace--at-right-room tally width) (string-width (concat scaled dot))))))
                 (list (cons (concat scaled dot (agent-workspace--fit name room)) tally)
                       (cons scaled tally)
                       (list scaled))))
              (t (list (cons (concat crew dot name) tally))))
        width)))))

;; ====== ITS WINDOW ======

(defun agent-workspace--sidebar-buffer (project)
  "PROJECT's lanes under treemacs (made the first time)."
  (let ((name (format " *crew · %s*" (file-name-nondirectory (directory-file-name project)))))
    (or (seq-find (lambda (buffer)
                    (equal (buffer-local-value 'agent-workspace--sidebar-project buffer) project))
                  (buffer-list))
        (with-current-buffer (generate-new-buffer name)
          (agent-workspace-sidebar-mode)
          (setq agent-workspace--sidebar-project project
                default-directory project)
          (current-buffer)))))

(defun agent-workspace--sidebar-window (frame)
  "The window showing a crew under treemacs in FRAME, or nil."
  (seq-find (lambda (window)
              (buffer-local-value 'agent-workspace--sidebar-project (window-buffer window)))
            (window-list frame 'nomini)))

(defun agent-workspace--sidebar-project-of (path)
  "The project of PATH, a folder treemacs shows, as the crews' key; or nil.
Asked of git once a folder; again for one that was no repository once a
crew's project holds it: git init since, its crew opened."
  (let ((known (gethash path agent-workspace--sidebar-projects)))
    (when (and (eq known :none)
               (let ((dir (file-name-as-directory (file-truename path))))
                 (seq-some (lambda (root) (string-prefix-p root dir))
                           (hash-table-keys agent-workspace--apps))))
      (setq known nil))
    (unless known
      (setq known (puthash path (or (condition-case nil
                                        (when-let* ((project (agent-workspace-project path)))
                                          (agent-workspace--root project))
                                      (error nil))
                                    :none)
                           agent-workspace--sidebar-projects)))
    (and (stringp known) known)))

(defun agent-workspace--sidebar-wanted (frame)
  "The project whose crew goes under treemacs in FRAME, or nil.
See THE CREW UNDER TREEMACS."
  (when (and agent-workspace-sidebar
             (fboundp 'treemacs-get-local-window)
             (frame-live-p frame)
             (not (frame-parameter frame 'agent-workspace))
             (not (frame-parent frame))
             (> (hash-table-count agent-workspace--apps) 0))
    (with-selected-frame frame
      (when-let* ((window (treemacs-get-local-window))
                  (path (with-current-buffer (window-buffer window)
                          (condition-case nil
                              (treemacs-project->path
                               (car (treemacs-workspace->projects (treemacs-current-workspace))))
                            (error nil))))
                  (project (agent-workspace--sidebar-project-of (file-name-as-directory path)))
                  ((agent-workspace--app project)))
        project))))

(defun agent-workspace--sidebar-fit (window project)
  "WINDOW, PROJECT's lanes' under treemacs, as tall as they are.
As `agent-workspace--lanes-size' makes it, whatever made it otherwise:
treemacs shown again (a workspace switch: quit, then split from it, half
each), a workspace's windows put back, a border dragged.  Against
treemacs's window: treemacs gives what it gains and takes what it frees,
another's window under treemacs (a workflow's runs) keeping its height."
  (condition-case nil
      (agent-workspace--lanes-size window (agent-workspace--lanes project)
                                   (and (fboundp 'treemacs-get-local-window) (treemacs-get-local-window)))
    (error nil)))

(defun agent-workspace--sidebar-show (frame project)
  "PROJECT's lanes under treemacs in FRAME: their window."
  (with-selected-frame frame
    (when-let* ((window (display-buffer-in-side-window
                         (agent-workspace--sidebar-buffer project)
                         `((side . ,(or (bound-and-true-p treemacs-position) 'left))
                           ;; treemacs's is -1 or 0 (as shown): under it.
                           (slot . 1)
                           (window-height . ,(agent-workspace--minimap-height project))
                           (dedicated . t)
                           (preserve-size . (nil . t))
                           (window-parameters . ((no-delete-other-windows . t)
                                                 (no-other-window . t)
                                                 (mode-line-format . none)
                                                 (tab-line-format . none)))))))
      (set-window-fringes window 0 0)
      window)))

(defun agent-workspace--sidebar-sync (&optional frame)
  "FRAME's crew under treemacs as it should be:
shown, for the project treemacs shows, as tall as its lanes; or gone (see
THE CREW UNDER TREEMACS)."
  (let* ((frame (or frame (selected-frame)))
         (project (agent-workspace--sidebar-wanted frame))
         (window (agent-workspace--sidebar-window frame)))
    (when (and window (not (equal (buffer-local-value 'agent-workspace--sidebar-project (window-buffer window))
                                  project)))
      (condition-case nil (delete-window window) (error nil))
      (setq window nil))
    (unless (equal (frame-parameter frame 'agent-workspace-sidebar) project)
      (set-frame-parameter frame 'agent-workspace-sidebar project)
      (force-mode-line-update t))
    (cond
     ((not project))
     ;; Put back as it was (a workspace's windows restored): drawn, if
     ;; something changed meanwhile.
     (window (if (gethash project agent-workspace--sidebar-stale)
                 (agent-workspace--sidebar-draw project)
               (agent-workspace--sidebar-fit window project)))
     ((agent-workspace--sidebar-show frame project)
      (agent-workspace--sidebar-draw project)))))

(defun agent-workspace--sidebar-state-h (frame)
  "FRAME's windows changed (one come or gone, resized, another buffer):
its crew under treemacs as it should be.  Nothing while no crew is open
and none is shown.  In `window-state-change-functions'."
  (when (or (> (hash-table-count agent-workspace--apps) 0)
            (frame-parameter frame 'agent-workspace-sidebar))
    (agent-workspace--sidebar-sync frame)))


(defun agent-workspace--sidebar-sync-all (&rest _)
  "Every frame's crew under treemacs as it should be."
  (mapc #'agent-workspace--sidebar-sync (frame-list)))

;; treemacs following another project (treemacs-project-follow-mode): its
;; crew, or none.

;; ====== DRAWING IT ======

(defun agent-workspace--sidebar-windows (project)
  "The windows showing PROJECT's lanes under treemacs."
  (seq-filter (lambda (window)
                (equal (buffer-local-value 'agent-workspace--sidebar-project (window-buffer window)) project))
              (apply #'append (mapcar (lambda (frame) (window-list frame 'nomini)) (frame-list)))))

(defun agent-workspace--sidebar-draw (project)
  "PROJECT's lanes under treemacs drawn again where they're shown:
as the minimap's (`agent-workspace--lanes-draw': its lines, padded, the
cursor on its lane), their window as tall as they are; again at the next
minute while a lane has something.  Shown nowhere: stale, drawn when their
window is put back (`agent-workspace--sidebar-sync').  Its role files
checked once a second at most (`agent-workspace--roles-checked')."
  (let* ((project (agent-workspace--root project))
         (windows (agent-workspace--sidebar-windows project)))
    (agent-workspace--sidebar-cancel project)
    (if (not windows)
        (puthash project t agent-workspace--sidebar-stale)
      (remhash project agent-workspace--sidebar-stale)
      (with-current-buffer (window-buffer (car windows))
        (let* ((agent-workspace--roles-checked (or agent-workspace--roles-checked t))
               (point (agent-workspace--lanes-draw (car windows) project)))
          (dolist (window windows)
            (set-window-point window point)
            (set-window-start window (point-min) t)
            (agent-workspace--sidebar-fit window project))))
      (when (agent-workspace--minimap-busy-p project)
        (agent-workspace--sidebar-later project (- 60.5 (mod (float-time) 60)))))))

(defun agent-workspace--sidebar-cancel (project)
  "PROJECT's lanes' redraw to come, cancelled."
  (when-let* ((timer (gethash project agent-workspace--sidebar-timers)))
    (cancel-timer timer))
  (remhash project agent-workspace--sidebar-timers))

(defun agent-workspace--sidebar-later (project seconds)
  "PROJECT's lanes drawn again in SECONDS, unless a redraw comes first."
  (unless (gethash project agent-workspace--sidebar-timers)
    (puthash project (run-at-time seconds nil #'agent-workspace--sidebar-draw project)
             agent-workspace--sidebar-timers)))

(defun agent-workspace--sidebar-changed-h (agent what)
  "AGENT did something, or its crew changed (WHAT):
its lanes under treemacs drawn again soon, if they're shown, else when
their window is put back; a crew made or gone, the frames' worked out
again.  In `agent-workspace-change-functions'."
  (let ((project (agent-workspace--root (agent-workspace-agent-project agent))))
    (when (memq what '(activity state created forgotten renamed colour role held loop closed))
      (if (not (agent-workspace--sidebar-windows project))
          (puthash project t agent-workspace--sidebar-stale)
        (let ((timer (gethash project agent-workspace--sidebar-timers)))
          (when (and timer (> (- (timer-until timer (current-time))) 0.25))
            (agent-workspace--sidebar-cancel project)))
        (agent-workspace--sidebar-later project 0.25)))))


(defun agent-workspace--sidebar-closing-h (project)
  "PROJECT's crew closing: its lanes' redraw cancelled;
shown under treemacs somewhere, the frames worked out again once it's
gone (no timer otherwise).  In `agent-workspace-closing-functions'."
  (let ((root (agent-workspace--root project)))
    (agent-workspace--sidebar-cancel root)
    (remhash root agent-workspace--sidebar-stale)
    (when (seq-some (lambda (frame) (equal (frame-parameter frame 'agent-workspace-sidebar) root))
                    (frame-list))
      (run-at-time 0 nil #'agent-workspace--sidebar-sync-all))))


;; ====== ITS COMMANDS ======

(defun agent-workspace--sidebar-go (project agent)
  "PROJECT's app, AGENT selected (nil: as it was)."
  (let ((default-directory project))
    (agent-workspace-open))
  (when (and agent (memq agent (agent-workspace-agents project)))
    (agent-workspace-select agent t)))

(defun agent-workspace-sidebar-open ()
  "RET under treemacs: the crew's app, the lane's agent selected."
  (interactive)
  (when agent-workspace--sidebar-project
    (agent-workspace--sidebar-go agent-workspace--sidebar-project
                                 (get-text-property (point) 'agent-workspace-minimap-agent))))

(defun agent-workspace-sidebar-click (event)
  "A click under treemacs (EVENT):
on a lane, the app with its agent selected; on the header line, the app."
  (interactive "e")
  (let* ((posn (event-start event))
         (window (posn-window posn)))
    (when (window-live-p window)
      (with-current-buffer (window-buffer window)
        (when agent-workspace--sidebar-project
          (agent-workspace--sidebar-go
           agent-workspace--sidebar-project
           (and (not (eq (posn-area posn) 'header-line))
                (posn-point posn)
                (get-text-property (posn-point posn) 'agent-workspace-minimap-agent))))))))

(provide 'agent-workspace-sidebar)

;;; agent-workspace-sidebar.el ends here
