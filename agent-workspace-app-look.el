;;; agent-workspace-app-look.el --- How an agent looks in the app  -*- lexical-binding: t; -*-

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

;; How an agent looks in the app.
;;
;; Glyphs: nerd icons in the GUI, in 2-column cells (Agent UI's
;; `agent-ui-even-glyphs'); in a terminal a Unicode set whose widths Emacs and
;; the terminal agree on.  Avatars: in the GUI a rounded square in the agent's
;; colour with its initial (dimmed while it waits; a dot for a raised hand,
;; done, stuck), in a terminal "▌A".  A state is never shown by colour alone:
;; its glyph and words always.  Colours are faces only: the agent's ANSI face's
;; foreground; success, warning, error and shadow for states.
;;
;; An agent's line (its pane's header line, or its bar when its pane is
;; folded): ▾/▸, avatar, name (↻ while it loops, ➀ made for one job, ⚠
;; while it's held behind the main branch at rest, why on hover), role,
;; state glyph and words, time; on the right its context used (20%,
;; agent-shell's colours for it), its panels counted (◫2), its permission
;; mode, model and branch, at the edge to the pixel; its canvas or a panel
;; full size in its pane (V): their tabs there instead.  Tinted in its
;; colour (30% its open pane's, 14% a bar), the warning colour for a raised
;; hand, its options then buttons before them (hands.el).  Under 90
;; columns: name, state, buttons, context and panels only.

;;; Code:

(require 'ansi-color)
(require 'cl-lib)
(require 'color)
(require 'subr-x)
(require 'svg)
(require 'map)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace-agent-folder "agent-workspace-worktree-borrow")
(declare-function agent-workspace-mode-of "agent-workspace-session")

(declare-function nerd-icons-mdicon "ext:nerd-icons")
(declare-function nerd-icons-codicon "ext:nerd-icons")
;; Emacs's own, in one built with a GUI only.
(declare-function font-info "ext:font.c")
;; Agent UI's (agent-ui-core.el), loaded before.
(declare-function agent-ui-even-glyphs "agent-ui-core")
(declare-function agent-ui-svg-image "agent-ui-core")
(declare-function agent-ui-svg-font "agent-ui-core")
(declare-function agent-ui-svg-fit-size "agent-ui-core")
(declare-function agent-ui-blend "agent-ui-core")
(declare-function agent-ui-color "agent-ui-core")
(declare-function agent-ui-background "agent-ui-core")
(declare-function agent-workspace-agent-panels "agent-workspace-panels")
(declare-function agent-workspace--tab-name "agent-workspace-app-stage")
(declare-function agent-workspace--background-words "agent-workspace-background")
(declare-function agent-workspace--favourite-mark "agent-workspace-favourites")
(declare-function agent-workspace--held "agent-workspace-worktree")
(declare-function agent-workspace--hold-button "agent-workspace-holds")
(declare-function agent-workspace--hold-shown "agent-workspace-holds")
(declare-function agent-workspace--hold-since "agent-workspace-holds")
(declare-function agent-workspace--last-role "agent-workspace-holds")
(declare-function agent-workspace--shown-role-text "agent-workspace-holds")
(declare-function agent-workspace-on-hold-p "agent-workspace-holds")
(declare-function agent-workspace--pin-mark "agent-workspace-pins")
(declare-function agent-workspace-once-mark "agent-workspace-once")
;; agent-shell's own, internal: guarded.
(declare-function agent-shell-subscribe-to "agent-shell")
(declare-function agent-shell--context-usage-face "agent-shell-usage")
(declare-function agent-shell--format-usage "agent-shell-usage")
(defvar agent-shell--state)

;; ====== VARIABLES ======

(defvar agent-workspace-glyphs
  ;; what          nerd icon                        terminal
  '((waking       "nf-md-progress_clock"            "◌")
    (working      "nf-md-play_circle_outline"       "▶")
    (hand         "nf-md-hand_back_right"           "!")
    (done         "nf-md-check_circle_outline"      "✓")
    (desk         "nf-md-circle_outline"            "○")
    (waiting      "nf-md-timer_sand"                "⧖")
    (nap          "nf-md-weather_night"             "☾")
    (loop         "nf-md-autorenew"                 "↻")
    (once         "nf-md-numeric_1_circle_outline"  "➀")
    (favourite    "nf-md-star"                      "★")
    (pin          "nf-md-pin"                       "⚲")
    (hold         "nf-md-pause"                     "⏸")
    (asleep       "nf-md-power_sleep"               "⏻")
    (pause        "nf-md-pause_circle_outline"      "⏸")
    (stuck        "nf-md-alert_outline"             "⚠")
    (home         "nf-md-home_outline"              "×")
    (canvas       "nf-md-view_dashboard_outline"    "◫")
    (branch       "nf-md-source_branch"             "⑂")
    (timer        "nf-md-timer_outline"             "⏱")
    (bottleneck   "nf-md-alert"                     "⚠")
    (held         "nf-md-alert"                     "⚠")
    (stalled      "nf-md-timer_sand_paused"         "⧗")
    (flow         "nf-md-sitemap_outline"           "⇶")
    (monitor      "nf-md-radar"                     "◎")
    (scaling      "nf-md-swap_vertical"             "⇅")
    (coordinator  "nf-md-robot"                     "☻")
    (automatic    "nf-md-console"                   ">")
    (activity     "nf-md-forum_outline"             "≡"))
  "Each glyph: a nerd icon (GUI) and its terminal glyph.
A role's comes from its file (icon: NERD GLYPH).")

(defconst agent-workspace--state-faces
  '((waking . shadow) (hand . warning) (done . success) (nap . shadow) (stuck . error)
    (asleep . shadow) (home . shadow))
  "A state's face (none: the default's).")

(defconst agent-workspace--mode-labels
  '(("default" . "default") ("acceptEdits" . "accept-edits") ("plan" . "plan")
    ("dontAsk" . "dont-ask") ("bypassPermissions" . "bypass-permissions"))
  "Claude Code's permission modes as they're shown: kebab-case.")

(defface agent-workspace-hover '((t :inherit hl-line))
  "An agent's line under the mouse."
  :group 'agent-workspace)

(defface agent-workspace-label '((t))
  "An agent's role, permission mode, branch glyph and the dots between.

An agent's role, permission mode, branch glyph and the dots between, on
its line (its bar, its pane's header line) and in its files' mode line: the
same for every agent, the colour of its state's words at the desk (none of
its own: the text's), readable on any agent's colour's tint (3.9 to 6.5 on
doom-one's; shadow was 1.1 to 1.9)."
  :group 'agent-workspace)

;; The steps of yours, as the issue list's badges have them.  A theme's own
;; colour where Emacs has a face for it, else an agent's colour, which has one
;; for a dark background and one for a light one.
(defface agent-workspace-step-yellow '((t :inherit ansi-color-yellow))
  "A step's badge in the issue list, yellow (use its foreground).
See `agent-workspace--step-faces'."
  :group 'agent-workspace)

(defface agent-workspace-step-orange '((t :inherit agent-workspace-colour-orange))
  "A step's badge in the issue list, orange (use its foreground).
See `agent-workspace--step-faces'."
  :group 'agent-workspace)

(defface agent-workspace-step-violet '((t :inherit agent-workspace-colour-violet))
  "A step's badge in the issue list, violet (use its foreground).
See `agent-workspace--step-faces'."
  :group 'agent-workspace)

(defface agent-workspace-step-green '((t :inherit ansi-color-green))
  "A step's badge in the issue list, green (use its foreground).
See `agent-workspace--step-faces'."
  :group 'agent-workspace)

(defface agent-workspace-step-to-do '((t :inherit agent-workspace-colour-teal))
  "The badge of to do in the issue list, teal (use its foreground)."
  :group 'agent-workspace)

(defconst agent-workspace--step-faces
  '(agent-workspace-step-yellow agent-workspace-step-orange agent-workspace-step-violet agent-workspace-step-green)
  "The faces of your steps' badges, in the flows' order, then again.
No blue, the ids' colour, nor red, an error's.")

;; ====== GLYPHS ======

(defun agent-workspace--drawing-frame ()
  "The frame the current buffer is drawn for:
the one of a window showing it, else the selected one (a GUI frame and a
terminal one on one Emacs: each app drawn for its own, whichever is
selected)."
  (window-frame (or (get-buffer-window (current-buffer) 'visible) (selected-window))))

(defun agent-workspace--graphic-p ()
  "Non-nil when drawing for a graphical frame:
the current buffer's (`agent-workspace--drawing-frame')."
  (display-graphic-p (agent-workspace--drawing-frame)))

(defmacro agent-workspace--in-drawing-frame (&rest body)
  "BODY with the current buffer's frame (`agent-workspace--drawing-frame')
selected, its glyphs measured with its fonts, if it's another live frame
than the selected one (a redraw from a timer while another is selected).
Its role files checked once a second at most meanwhile
\(`agent-workspace--roles-checked'): BODY draws lines."
  (declare (indent 0) (debug t))
  ;; dlet: the files expanding it needn't declare the variable.
  `(dlet ((agent-workspace--roles-checked (or agent-workspace--roles-checked t)))
     (let ((frame (agent-workspace--drawing-frame)))
       (if (or (eq frame (selected-frame)) (not (frame-live-p frame)))
           (progn ,@body)
         (with-selected-frame frame ,@body)))))

(defun agent-workspace--click-drop-region (event)
  "The region that EVENT's press left dropped, in the buffer clicked.
EVENT a click: its press ran Emacs's `mouse-drag-region', or Evil's,
which leaves an active mark there.  The press isn't bound in a button's
keymap instead: Evil's binding wins over it."
  (with-current-buffer (window-buffer (posn-window (event-end event)))
    (deactivate-mark)))

(defun agent-workspace--click-command (press)
  "A command for a click on a button: PRESS called, no region left.
The region is dropped first (`agent-workspace--click-drop-region'), as
PRESS may draw the button's buffer again."
  (lambda (event)
    (interactive "e")
    (agent-workspace--click-drop-region event)
    (funcall press)))

(defun agent-workspace--put-mark (at)
  "The mark put at AT, its place in the current buffer drawn again.
A region active stays so.  AT nil, its place gone: the region dropped,
as erasing the buffer left the mark at its top."
  (cond ((not (mark t)))
        (at (set-marker (mark-marker) at))
        ;; Its text, now from the top, not in the primary selection.  A
        ;; command named: Evil leaves its visual state only for one, and a
        ;; timer has none.
        (t (let ((select-active-regions nil)
                 (this-command (or this-command 'agent-workspace--put-mark)))
             (deactivate-mark)))))

(defvar agent-workspace--nerd-font 'unknown
  "Whether the nerd icons' font is installed:
t, nil, or `unknown' (not looked for yet).")

(defun agent-workspace--nerd-family ()
  "The nerd icons' font family (nerd-icons's, \"Symbols Nerd Font Mono\")."
  (or (bound-and-true-p nerd-icons-font-family) "Symbols Nerd Font Mono"))

(defun agent-workspace--nerd-font-p ()
  "Non-nil if the nerd icons' font is installed (looked for once):
without it (Linux by default) every icon is a box."
  (when (eq agent-workspace--nerd-font 'unknown)
    (setq agent-workspace--nerd-font
          (and (condition-case nil (find-font (font-spec :family (agent-workspace--nerd-family))) (error nil)) t)))
  agent-workspace--nerd-font)

(defun agent-workspace--nerd (name)
  "The nerd icon NAME (\"nf-md-hammer\", a codicon \"nf-cod-bug\").

The nerd icon NAME (\"nf-md-hammer\", a codicon \"nf-cod-bug\"), or nil
without nerd-icons or its font (the plain glyphs then, as in a terminal)."
  ;; `featurep' first: a `require' for each icon drawn is slow, as in
  ;; `agent-workspace-colour-face'.
  (when (and name
             (or (featurep 'nerd-icons) (require 'nerd-icons nil t))
             (agent-workspace--nerd-font-p))
    (condition-case nil
        (substring-no-properties
         (cond ((string-prefix-p "nf-md-" name) (nerd-icons-mdicon name))
               ((string-prefix-p "nf-cod-" name) (nerd-icons-codicon name))))
      (error nil))))

(defun agent-workspace-glyph (what &optional face)
  "WHAT's glyph (a key of `agent-workspace-glyphs', or (NERD . GLYPH)), in FACE:
two columns wide."
  (let* ((entry (if (consp what) (list (car what) (cdr what)) (alist-get what agent-workspace-glyphs)))
         (nerd (and (agent-workspace--graphic-p) (agent-workspace--nerd (car entry))))
         (glyph (if nerd
                    (propertize nerd 'face (delq nil (list (list :family (agent-workspace--nerd-family)) face)))
                  (propertize (or (cadr entry) "?") 'face face))))
    (concat glyph (make-string (max 0 (- 2 (string-width glyph))) ?\s))))

(defun agent-workspace--glyph-figure (glyph figure)
  "GLYPH (`agent-workspace-glyph''s, two columns) before FIGURE (a count).

GLYPH before FIGURE (a count, a duration): \"✓12\" in a terminal, GLYPH's
blank left out; \"✓ 12\" in the GUI, where a nerd icon is wider than its
column: its blank the gap after it (`agent-ui-even-glyphs' narrows it by
as much), else the icon touches FIGURE."
  (concat (if (agent-workspace--graphic-p) glyph (string-trim-right glyph)) figure))

(defcustom agent-workspace-issue-types
  '(("bug"      "nf-cod-bug"       error)
    ("feature"  "nf-cod-sparkle"   success)
    ("task"     "nf-cod-checklist" font-lock-function-name-face)
    ("epic"     "nf-cod-milestone" font-lock-constant-face)
    ("chore"    "nf-cod-tools"     shadow)
    ("decision" "nf-cod-law"       font-lock-type-face))
  "How an issue's type is drawn: (TYPE ICON FACE).
TYPE is Beads' (bd's issue_type), ICON a nerd icon's name (a codicon:
its first letter in a terminal), FACE its colour.  A type not here: a
dim dot."
  :type '(repeat (list string string face))
  :group 'agent-workspace)

(defun agent-workspace--type-look (type)
  "How an issue's TYPE is drawn: (TYPE ICON FACE), or nil.
See `agent-workspace-issue-types'."
  (and type (assoc type agent-workspace-issue-types)))

(defun agent-workspace-type-glyph (type &optional dim)
  "An issue's TYPE (bd's issue_type), one column, its word on hover:
in the GUI the Beads panel's icon in its colour
\(`agent-workspace--type-look'); in a terminal, where its word is too
wide, its first letter in that colour; a type it has no look for, or
none, a dim ·.  DIM (a done issue's): shadow, not its colour."
  (let* ((look (agent-workspace--type-look type))
         (face (if (or dim (not look)) 'shadow (nth 2 look)))
         (icon (and look (agent-workspace--graphic-p) (agent-workspace--nerd (nth 1 look))))
         (glyph (cond (icon (propertize icon 'face (list (list :family (agent-workspace--nerd-family)) face)))
                      (look (propertize (substring type 0 1) 'face face))
                      (t (propertize "·" 'face 'shadow)))))
    (if (and type (not (string-empty-p type)))
        (propertize glyph 'help-echo type)
      glyph)))

(defun agent-workspace-role-glyph (agent &optional face name)
  "AGENT's role's glyph (its icon), in FACE.
NAME: that role's instead, \"reviewer\"."
  (let* ((role (if name
                   (funcall agent-workspace-role-function (agent-workspace-agent-project agent) name)
                 (agent-workspace-role agent)))
         (icon (plist-get role :icon)))
    (agent-workspace-glyph (cons (and icon (concat "nf-" (string-remove-prefix "nf-" icon)))
                                 (or (plist-get role :glyph) "▶"))
                           face)))

;; ====== AN AGENT ======

(defun agent-workspace--fg (agent)
  "AGENT's colour as a face:
its ANSI face's foreground only (those have a background too)."
  (list :foreground (face-foreground (agent-workspace-agent-face agent) nil t)))

(defun agent-workspace-dim-p (agent)
  "Non-nil if AGENT is drawn dimmed:
it isn't there to work (waking, asleep, gone home)."
  (memq (agent-workspace-agent-state agent) '(waking asleep home)))

(defun agent-workspace-state-face (agent)
  "AGENT's state's face, or nil."
  (alist-get (agent-workspace-agent-state agent) agent-workspace--state-faces))

(defun agent-workspace-state-glyph (agent)
  "AGENT's state's glyph: its role's while it works.
Held at rest, ⏸; in its minute to look, that of a turn done."
  (let ((face (agent-workspace-state-face agent)))
    (pcase (agent-workspace--hold-shown agent)
      ('held (agent-workspace-glyph 'hold))
      ('look (agent-workspace-glyph 'done 'success))
      (_ (if (eq (agent-workspace-agent-state agent) 'working)
             (agent-workspace-role-glyph agent face)
           (agent-workspace-glyph (agent-workspace-agent-state agent) face))))))

(defun agent-workspace-state-words (agent)
  "AGENT's state in words, as its bar says them after its glyph.
Held at rest, \"held\"; in its minute to look, \"done, have a look\"."
  (pcase (agent-workspace--hold-shown agent)
    ('held "held")
    ('look (propertize "done, have a look" 'face 'success))
    (_ (agent-workspace--state-words agent))))

(defun agent-workspace--state-words (agent)
  "AGENT's state alone in words (`agent-workspace-state-words').

In its state's face: \"at the desk\", \"wants to run npm install\",
gone home struck through, then why if that's known.  Working, its
issue alone, \"proj-a1b\", or \"\" on none: the sentences say
\"working on proj-a1b\"
\(`agent-workspace-state-text').  Waiting, what on: \"2 commands\"
\(\"waiting on 2 commands\")."
  (let ((text (pcase (agent-workspace-agent-state agent)
                ;; Its role's icon before them says what it does.
                ('working (string-join (delq nil (list (agent-workspace-agent-issue agent)
                                                       (agent-workspace--giving-text agent)))
                                       ", "))
                ;; Its glyph says it waits.
                ('waiting (string-join (delq nil (list (agent-workspace--background-words agent)
                                                       (agent-workspace--giving-text agent)))
                                       ", "))
                (_ (agent-workspace-state-text agent))))
        (face (agent-workspace-state-face agent)))
    (pcase (agent-workspace-agent-state agent)
      ('home (concat (propertize text 'face '(shadow (:strike-through t)))
                     ;; Why, if its session ended by itself and that's known.
                     (when-let* ((why (agent-workspace-agent-error agent)))
                       (propertize (concat ": " (car (split-string why "\n"))) 'face 'shadow))))
      ('stuck (propertize (if-let* ((error (agent-workspace-agent-error agent)))
                              (format "%s: %s" text (car (split-string error "\n")))
                            text)
                          'face 'error))
      (_ (if face (propertize text 'face face) text)))))

(defun agent-workspace-time (agent)
  "How long AGENT's turn has run (\"4m\", \"1h 12m\"), or nil."
  (when-let* ((since (agent-workspace-agent-since agent)))
    (agent-workspace--time-since since)))

(defun agent-workspace--time-since (since)
  "How long ago SINCE, a `float-time', was: \"18s\", \"4m\", \"1h 12m\"."
  (let* ((seconds (max 0 (- (float-time) since)))
         (m (floor seconds 60)))
    (cond ((< m 1) (format "%ds" (floor seconds)))
          ((< m 60) (format "%dm" m))
          (t (format "%dh %dm" (/ m 60) (% m 60))))))

(defun agent-workspace-time-text (agent time)
  "AGENT's turn TIME in its state's face, as its state's words:
the text's while it works (shadow was 1.1 to 1.6 contrast on its
colour's tint), dimmed while it isn't there to work."
  (if-let* ((face (agent-workspace-state-face agent))) (propertize time 'face face) time))

(defun agent-workspace--avatar-box (text initial face &optional dim badge family)
  "TEXT, an avatar's two columns (\"▌A\"), drawn as a box in the GUI.
INITIAL on a rounded box in FACE's colour (DIM: blended into the
background), a dot in the face BADGE on its corner, if any.  FAMILY:
INITIAL's font, a nerd icon's; nil, the text's.  In a terminal, or
without SVG, TEXT as it is."
  (if (not (and (agent-workspace--graphic-p) (image-type-available-p 'svg)
                (fboundp 'agent-ui-svg-image)))
      text
    (let* ((lh (frame-char-height))
           (w (* 2 (frame-char-width)))
           (bg (agent-ui-background))
           (colour (agent-ui-color face))
           (svg (svg-create w lh)))
      (svg-rectangle svg 1 1 (- w 2) (- lh 2) :rx 3.5 :fill (if dim (agent-ui-blend bg colour 0.4) colour))
      (svg-text svg initial :x (/ w 2.0) :y (* 0.74 lh) :text-anchor "middle"
                :font-size (round (* 0.66 lh)) :font-weight "bold"
                :font-family (or family (agent-ui-svg-font)) :fill bg)
      (when badge
        (svg-circle svg (- w 3.5) 3.5 3.2 :fill (agent-ui-color badge) :stroke bg :stroke-width 1.2))
      (propertize text 'display (agent-ui-svg-image svg)))))

(defun agent-workspace-agent-avatar (agent)
  "AGENT's avatar, two columns:
in the GUI its initial on its colour (dimmed while it isn't there to
work, a dot for a raised hand, done, stuck); in a terminal ▌A."
  (let ((initial (upcase (substring (agent-workspace-agent-name agent) 0 1)))
        (dim (agent-workspace-dim-p agent))
        (fg (agent-workspace--fg agent)))
    (agent-workspace--avatar-box
     (concat (propertize "▌" 'face fg)
             (propertize initial 'face (if dim '(shadow bold) (list fg 'bold))))
     initial (agent-workspace-agent-face agent) dim
     (pcase (agent-workspace-agent-state agent)
       ('hand 'warning) ('stuck 'error) ('done 'success)))))

(defun agent-workspace--gone-avatar (name)
  "The avatar of NAME, no agent of the crew (it left), two columns.
As `agent-workspace-agent-avatar', in grey, no dot: in the GUI its
initial on the shadow face's colour; in a terminal ▌A in that face."
  (let ((initial (upcase (substring name 0 1))))
    (agent-workspace--avatar-box (propertize (concat "▌" initial) 'face 'shadow) initial 'shadow)))

;; The coordinator isn't in the crew's list of agents: what draws a name not
;; found there checks for its own first, else it looks like one that left.
(defun agent-workspace--coordinator-fg ()
  "The coordinator's colour as a face: its grey, the foreground only."
  (list :foreground (face-foreground 'agent-workspace-coordinator nil t)))

(defun agent-workspace--coordinator-avatar (&optional asks)
  "The coordinator's avatar, two columns, as wide as an agent's.
A robot (`agent-workspace-glyphs'' coordinator) after the bar, ▌☻ in a
terminal; in the GUI on a box in its grey, as an agent's initial.  ASKS:
it asks you, a dot on its box."
  (let* ((fg (agent-workspace--coordinator-fg))
         (robot (substring (agent-workspace-glyph 'coordinator fg) 0 1)))
    (agent-workspace--avatar-box
     (concat (propertize "▌" 'face fg) robot)
     (substring-no-properties robot) 'agent-workspace-coordinator nil (and asks 'warning)
     ;; Its icon, or without the icons' font its glyph for a terminal.
     (and (plist-get (car-safe (get-text-property 0 'face robot)) :family) (agent-workspace--nerd-family)))))

(defun agent-workspace--coordinator-name-text ()
  "The coordinator's name, bold in its colour, as an agent's."
  (propertize agent-workspace-coordinator-name 'face (list (agent-workspace--coordinator-fg) 'bold)))

(defun agent-workspace-held-mark (agent &optional who)
  "A ⚠ if AGENT is held behind the main branch, at rest, else nil.

A ⚠ (`agent-workspace-glyphs'' held, one glyph, in the warning face) if
AGENT is held behind the main branch, at rest (worktree.el's AT REST, AT
MAIN'S TIP); why on hover, after WHO if given: \"ada · builder: stays on
agent/ada, behind main: it holds commits main hasn't\"."
  (when-let* (((fboundp 'agent-workspace--held))
              (why (agent-workspace--held agent)))
    (propertize (string-trim-right (agent-workspace-glyph 'held 'warning))
                'help-echo (if who (format "%s: %s" who why) why))))

(defconst agent-workspace--loop-echo "It loops: once free, it's given the next ready issue (L)"
  "What a looping agent's ↻ says on hover, on its line and its lane.")

(defun agent-workspace-agent-name-text (agent)
  "AGENT's name, bold in its colour (dimmed while it isn't there to work)."
  (propertize (agent-workspace-agent-name agent)
              'face (if (agent-workspace-dim-p agent) '(shadow bold) (list (agent-workspace--fg agent) 'bold))))

(defun agent-workspace-mode-label (mode)
  "MODE (its kind's id) as it's shown.
Claude Code's kebab-case (acceptEdits: accept-edits); a URL its last
part (Copilot's https://agentclientprotocol.com/...#plan: plan)."
  (or (cdr (assoc mode agent-workspace--mode-labels))
      (and (string-match "\\`https?://[^#]*#\\(.+\\)\\'" mode) (match-string 1 mode))
      mode))

;; ====== ITS CONTEXT ======

(defun agent-workspace-usage (agent)
  "How full AGENT's context is:
its session's usage (agent-shell's :usage, :context-used of
:context-size tokens), or nil before it says."
  (when-let* ((buffer (agent-workspace-agent-buffer agent))
              ((buffer-live-p buffer))
              ((local-variable-p 'agent-shell--state buffer))
              (usage (map-elt (buffer-local-value 'agent-shell--state buffer) :usage))
              (used (map-elt usage :context-used))
              (size (map-elt usage :context-size))
              ((and (numberp used) (numberp size) (> used 0) (> size 0))))
    usage))

(defun agent-workspace-usage-text (agent)
  "AGENT's context used, a whole percentage (\"20%\")
in agent-shell's colour for it (green, from 60% yellow, from 85% red);
its tokens and cost on hover, as agent-shell's own indicator. nil before
its session says, or with an agent-shell that lacks these (internal)
functions."
  (when-let* (((fboundp 'agent-shell--context-usage-face))
              (usage (agent-workspace-usage agent)))
    (let ((percent (floor (* 100.0 (map-elt usage :context-used)) (map-elt usage :context-size))))
      (propertize (format "%d%%" percent)
                  'face (agent-shell--context-usage-face percent)
                  'help-echo (and (fboundp 'agent-shell--format-usage) (agent-shell--format-usage usage))))))

(defun agent-workspace--usage-watch (agent buffer)
  "AGENT's session BUFFER followed:
its line drawn again as its context's usage changes (agent-shell's
usage-update) and at a turn's end.  In
`agent-workspace-session-functions'."
  (agent-shell-subscribe-to
   :shell-buffer buffer
   :on-event (lambda (event)
               (when (and (memq (alist-get :event event) '(usage-update turn-complete))
                          (eq (agent-workspace-agent-buffer agent) buffer))
                 (agent-workspace--changed agent 'usage)))))


;; ====== A STEP'S BADGE ======

(defun agent-workspace--drawn-background ()
  "The current buffer's background: its default face's, remapped or not.
A buffer may have one of its own (solaire-mode's darker one)."
  (let ((specs (cdr (assq 'default face-remapping-alist))))
    (or (seq-some (lambda (spec)
                    (let ((colour (cond ((eq spec 'default) nil)
                                        ((facep spec) (face-background spec nil t))
                                        ((consp spec) (plist-get spec :background)))))
                      (and (stringp colour) (not (string-prefix-p "unspecified" colour)) colour)))
                  (if (keywordp (car-safe specs)) (list specs) (ensure-list specs)))
        (agent-ui-background))))

(defun agent-workspace--contrast (a b)
  "The contrast of the colours A and B, WCAG's: 1 (the same) to 21."
  (let ((lights (mapcar (lambda (colour) (nth 1 (apply #'color-srgb-to-xyz (color-name-to-rgb colour))))
                        (list a b))))
    (/ (+ (apply #'max lights) 0.05) (+ (apply #'min lights) 0.05))))

(defun agent-workspace--readable (colour background &optional share)
  "COLOUR, or if text in it can't be read on BACKGROUND, the nearest that can.
Nearer to the text's colour then.  A light theme's colours are made for
its background, and a tint of them is too near many (doom-one-light's
teal: 1.9): 4.5 there.  A dark one's stand out more: 3.
SHARE: it's read on BACKGROUND with that much of itself in it, its tint."
  (let ((text (agent-ui-color 'default))
        (least (if (color-dark-p (color-name-to-rgb background)) 3 4.5)))
    (or (cl-loop for tenths from 0 to 9
                 for near = (if (= tenths 0) colour (agent-ui-blend colour text (/ tenths 10.0)))
                 for behind = (if share (agent-ui-blend background near share) background)
                 when (>= (agent-workspace--contrast near behind) least) return near)
        text)))

(defun agent-workspace--theme-background ()
  "The theme's background, the default face's.
A terminal that doesn't say its own: white if it's a light one, else black."
  (let ((background (face-background 'default nil t)))
    (if (and (or (null background) (string-prefix-p "unspecified" background))
             (eq (frame-parameter nil 'background-mode) 'light))
        "#ffffff"
      (agent-ui-background))))

(defun agent-workspace--stands-out-p (face)
  "Non-nil if FACE's colour can be told from the theme's background.
A contrast of 2, 2.5 on a light background: less than text wants
\(`agent-workspace--readable'), as it's for a colour lost in the
background, as doom-one's black (1) or a light theme's white (1.1,
modus-operandi's 2.4), not for one that's only pale.  A FACE that isn't
one, or whose colour Emacs doesn't know, isn't judged."
  (let ((colour (and (facep face) (agent-ui-color face)))
        (background (agent-workspace--theme-background)))
    (or (null colour)
        (not (color-name-to-rgb colour))
        (>= (agent-workspace--contrast colour background)
            (if (color-dark-p (color-name-to-rgb background)) 2 2.5)))))

(defun agent-workspace--readable-face (face)
  "A face in FACE's colour made readable on the theme's background.
And on an agent's line, tinted with it (`agent-workspace-line').  A named
one, `agent-workspace-readable-7f848e': callers ask for its foreground."
  (let* ((colour (agent-workspace--readable (agent-ui-color face) (agent-workspace--theme-background) 0.3))
         (readable (intern (concat "agent-workspace-readable-" (string-remove-prefix "#" colour)))))
    (unless (facep readable)
      (make-face readable)
      (set-face-foreground readable colour))
    readable))

(defun agent-workspace--step-badge (name face count)
  "The badge of the step NAME, then COUNT, in FACE's colour: \" open  2\".
NAME bold on a tint of its colour, a blank on each side of it in the
badge; in the GUI its corners rounded.  With 256 colours or fewer, no
tint, as `agent-workspace--tint'."
  (let* ((background (agent-workspace--drawn-background))
         (tint (and (not (< 0 (display-color-cells) 257))
                    (agent-ui-blend background (agent-ui-color face) 0.24)))
         (colour (agent-workspace--readable (agent-ui-color face) (or tint background)))
         (label (propertize (concat " " name " ")
                            'face `(:foreground ,colour ,@(and tint (list :background tint)) :weight bold))))
    (concat (if (and tint (agent-workspace--graphic-p) (image-type-available-p 'svg)
                     (fboundp 'agent-ui-svg-image))
                (propertize label 'display (agent-workspace--step-badge-image name colour tint))
              label)
            (propertize (format " %d" count) 'face (list :foreground colour)))))

(defun agent-workspace--step-badge-image (name colour tint)
  "The step NAME's badge as an image, its text in COLOUR on TINT.
As wide as NAME and a blank on each side, its letters where the buffer's
are."
  (let* ((lh (frame-char-height))
         (label (concat " " name " "))
         (w (* (string-width label) (frame-char-width)))
         (font (and (display-graphic-p) (font-info (face-font 'default))))
         (svg (svg-create w lh)))
    (svg-rectangle svg 0 1 w (- lh 2) :rx 3.5 :fill tint)
    (svg-text svg name :x (/ w 2.0) :y (if font (aref font 8) (* 0.77 lh)) :text-anchor "middle"
              :font-size (agent-ui-svg-fit-size label lh w) :font-weight "bold"
              :font-family (agent-ui-svg-font) :fill colour)
    (agent-ui-svg-image svg)))

;; ====== ITS LINE ======

(defun agent-workspace--fit (text width)
  "TEXT cut to WIDTH columns, … where cut."
  (if (<= (string-width text) width) text (truncate-string-to-width text width nil nil "…")))

(defun agent-workspace--tint-colour (face share)
  "The background with SHARE of FACE's colour in it, or nil: no tint.
None with 256 colours or fewer (a terminal's): a blend from the theme's
background there maps to odd colours (amber as dark red, magenta as
navy), dim text on it unreadable.  (No display, 0 colours: batch Emacs,
tinted.)"
  (unless (< 0 (display-color-cells) 257)
    (agent-ui-blend (agent-ui-background) (agent-ui-color face) share)))

(defun agent-workspace--tint (text face share)
  "TEXT with FACE's colour (SHARE of it) behind it.
As it is where there's no tint (`agent-workspace--tint-colour')."
  (if-let* ((tint (agent-workspace--tint-colour face share))
            (text (copy-sequence text)))
      (progn
        (add-face-text-property 0 (length text) (list :background tint) t text)
        text)
    text))

(defun agent-workspace--shown-role (agent face share)
  "AGENT's role as its line says it, on SHARE of FACE's colour behind it.
The one it last had is dimmed: the text's colour, 0.7 of it over what's
behind it, so that it reads on any agent's tint (shadow doesn't).  Shadow
with fewer than 256 colours, which have no such grey."
  (propertize (agent-workspace--shown-role-text agent)
              'face (cond ((not (agent-workspace--last-role agent)) 'agent-workspace-label)
                          ((< 0 (display-color-cells) 256) 'shadow)
                          (t (list :foreground
                                   (agent-ui-blend (or (agent-workspace--tint-colour face share) (agent-ui-background))
                                                   (agent-ui-color 'default) 0.7))))))

(defun agent-workspace--percent-escaped (text)
  "TEXT for a header or mode line, where a % starts a construct:
each % doubled as itself, its colour, hover and keys kept
\(`string-replace''s %% has none: a coloured 20% lost its colour)."
  (let ((parts nil) (start 0) at)
    (while (setq at (string-search "%" text start))
      (push (substring text start (1+ at)) parts)
      (push (substring text at (1+ at)) parts)
      (setq start (1+ at)))
    (apply #'concat (nreverse (cons (substring text start) parts)))))

(defun agent-workspace--at-right-room (right width)
  "The columns `agent-workspace--at-right' has for its LEFT beside RIGHT.
WIDTH: its line's."
  (- width (string-width right) (if (agent-workspace--graphic-p) 2 3)))

(defun agent-workspace--at-right-first (choices width)
  "The first of CHOICES that fits whole in WIDTH columns, none cut.
Each (LEFT . RIGHT), RIGHT nil for nothing there, drawn as
`agent-workspace--at-right' does.  None fits: the last, cut."
  (let ((choice (or (seq-find (pcase-lambda (`(,left . ,right))
                                (<= (string-width left) (agent-workspace--at-right-room (or right "") width)))
                              choices)
                    (car (last choices)))))
    (agent-workspace--at-right (car choice) (or (cdr choice) "") width)))

(defun agent-workspace--at-right (left right width &optional fill)
  "LEFT, then RIGHT at the window's right edge.

LEFT, then RIGHT at the window's right edge (to the pixel in the GUI, its
glyphs evened), LEFT cut to WIDTH's columns left; the line to the edge in
the GUI, and in a terminal too with FILL (an agent's line, tinted to its
window's last column: a bar's $ there is a space in its tint).

In the GUI nothing follows the glyph at the edge: RIGHT's blanks at its
end (the space of \"4 \") are the line's last glyph, a stretch to the
edge.  A glyph after one that reaches the edge, a stretch of no width
too, makes the line a cut one to Emacs, its arrow in the right fringe."
  (let* ((right (agent-ui-even-glyphs right))
         (gui (agent-workspace--graphic-p))
         ;; In a terminal `right' is past the window's border column, and the
         ;; last column is kept for a $: two short of it; LEFT a column
         ;; shorter still, a gap between them (the two columns aren't one).
         (end (if gui (list (string-pixel-width right)) (+ 2 (string-width right))))
         (left (agent-workspace--fit left (max 10 (agent-workspace--at-right-room right width))))
         ;; Where RIGHT's blanks at its end start, in the GUI: from there a
         ;; stretch, to the edge however RIGHT's width was measured (a
         ;; bar's icons drawn a few pixels narrower: its tint still to the
         ;; edge).
         (blanks (if gui (length (string-trim-right right " +")) (length right))))
    (concat left
            (propertize " " 'display `(space :align-to (- right ,end)))
            (substring right 0 blanks)
            (cond ((< blanks (length right))
                   (propertize (substring right blanks) 'display '(space :align-to right)))
                  ((and fill (not gui)) (propertize " " 'display '(space :align-to right)))
                  (t "")))))

(defun agent-workspace-badge (agent)
  "AGENT's panels counted, \"◫2\" (their names its help), or nil if it has none."
  (when-let* (((fboundp 'agent-workspace-agent-panels))
              (panels (agent-workspace-agent-panels agent)))
    (propertize (agent-workspace--glyph-figure (agent-workspace-glyph 'canvas) (number-to-string (length panels)))
                'help-echo (format "Its panels: %s (v shows them)"
                                   (mapconcat #'agent-workspace--tab-name panels ", ")))))

(defun agent-workspace-line (agent width &optional open folded tabs)
  "AGENT's line, WIDTH columns:
its pane's header line (OPEN: its pane is the open one, tinted brighter)
or its bar (FOLDED: ▸).  A star before its name if it's a favourite, a
blank as wide if another is (`agent-workspace--favourite-mark'); after
it, a ⚲ if it's pinned (`agent-workspace--pin-mark'), a ➀ if it was
made for one job (`agent-workspace-once-mark'), a ⚠ while it's held at
rest (`agent-workspace-held-mark').  A worker you hold, or whose step has
just ended while you look, says so, with its time at rest.  A worker at
rest has the role it last had, dimmed (`agent-workspace--shown-role'); the
button that holds or releases it is at its right
\(`agent-workspace--hold-button').  TABS (its canvas and panels', one
shown full size in its pane) at its right, for its mode, model and
branch."
  (let* ((hand (eq (agent-workspace-agent-state agent) 'hand))
         (sep (propertize " · " 'face 'agent-workspace-label))
         (narrow (< width 90))
         (behind (if hand 'warning (agent-workspace-agent-face agent)))
         (share (if open 0.3 0.14))
         (time (if-let* ((since (agent-workspace--hold-since agent)))
                   (agent-workspace--time-since since)
                 (agent-workspace-time agent)))
         (left (concat (if folded "▸" "▾") " "
                       (agent-workspace-agent-avatar agent) " "
                       (if (fboundp 'agent-workspace--favourite-mark) (agent-workspace--favourite-mark agent) "")
                       (agent-workspace-agent-name-text agent)
                       (if (and (agent-workspace-agent-loop agent) (not (agent-workspace-on-hold-p agent)))
                           (concat " " (propertize (string-trim-right (agent-workspace-glyph 'loop))
                                                   'help-echo agent-workspace--loop-echo))
                         "")
                       (if-let* ((pin (agent-workspace--pin-mark agent))) (concat " " (string-trim-right pin)) "")
                       ;; Made for one job, it never loops.
                       (if-let* ((once (agent-workspace-once-mark agent))) (concat " " (string-trim-right once)) "")
                       (if-let* ((held (agent-workspace-held-mark agent))) (concat " " held) "")
                       (if narrow "" (concat sep (agent-workspace--shown-role agent behind share)))
                       sep
                       (let ((words (agent-workspace-state-words agent)))
                         (if (string-empty-p words)
                             ;; Working on no issue: its role's icon alone, the time's dot right after it.
                             (string-trim-right (agent-workspace-state-glyph agent))
                           (concat (agent-workspace-state-glyph agent) words)))
                       (if time (concat sep (agent-workspace-time-text agent time)) "")
                       ;; Its events waiting (inbox.el).
                       (if-let* ((mail (and (fboundp 'agent-workspace-inbox-badge)
                                            (agent-workspace-inbox-badge agent))))
                           (concat sep mail)
                         "")))
         (mode (agent-workspace-mode-of agent))
         (model (agent-workspace-model-of agent))
         (buttons (if hand
                      (and (fboundp 'agent-workspace--hand-buttons)
                           (agent-workspace--hand-buttons
                            agent (agent-workspace--ask-key (agent-workspace-agent-ask agent))))
                    (agent-workspace--hold-button agent)))
         (badge (and (not tabs) (agent-workspace-badge agent)))
         ;; Its context used, first after its buttons.
         (usage (agent-workspace-usage-text agent))
         (right (cond
                 (tabs (concat (if buttons (concat buttons "  ") "") (if usage (concat usage "  ") "") tabs " "))
                 (narrow (concat (string-join (delq nil (list buttons usage badge)) " ") " "))
                 (t (let ((settings (string-join (delq nil (list (and mode (agent-workspace-mode-label mode)) model))
                                                 " ")))
                      (concat (if buttons (concat buttons "  ") "")
                              (if usage (concat usage "  ") "")
                              (if badge (concat badge "  ") "")
                              (propertize settings 'face 'agent-workspace-label)
                              (when-let* ((branch (agent-workspace-agent-branch agent)))
                                (concat (if (string-empty-p settings) "" sep)
                                        (propertize (concat (agent-workspace-glyph 'branch 'agent-workspace-label) branch)
                                                    'help-echo (format "Its worktree: %s"
                                                                       (abbreviate-file-name
                                                                        (or (agent-workspace-agent-folder agent) ""))))))
                              " ")))))
         (line (agent-workspace--at-right left right width t)))
    (agent-ui-even-glyphs
     (agent-workspace--tint line behind share))))

;; ====== THE TALLY ======

(defun agent-workspace-tally (agents &optional states)
  "AGENTS counted by what needs you:
working (waiting on its background work too: work, its turn over),
hands raised, done, stuck (\"▶2 !1 ✓1\"), each its glyph and count (a
gap between in the GUI: `agent-workspace--glyph-figure'); nil if none.
STATES: only those (`hand', `done', `stuck': what needs you)."
  (let ((parts nil))
    (pcase-dolist (`(,state ,face . ,counted) '((working nil working waiting) (hand warning hand)
                                                (done success done) (stuck error stuck)))
      (let ((n (if (and states (not (memq state states)))
                   0
                 (seq-count (lambda (agent) (memq (agent-workspace-agent-state agent) counted)) agents))))
        (when (> n 0)
          (push (agent-workspace--glyph-figure (agent-workspace-glyph state face)
                                               (propertize (number-to-string n) 'face face))
                parts))))
    (when parts (string-join (nreverse parts) " "))))

(provide 'agent-workspace-app-look)

;;; agent-workspace-app-look.el ends here
