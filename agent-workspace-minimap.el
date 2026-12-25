;;; agent-workspace-minimap.el --- The crew's minimap: what each agent did  -*- lexical-binding: t; -*-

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

;; The crew's minimap: what each agent did, minute by minute, under the issue
;; list.
;;
;; A line an agent, in the crew's order, never moving as it starts or stops
;; working (activity.el's data): its avatar and its role's icon (its name
;; and role on hover; a ⚠ in its place while it's held behind the main
;; branch at rest, why on hover), ↻ while it loops (what a loop does on
;; hover), ➀ made for one job (who made it on hover), two blank columns
;; otherwise, its last `agent-workspace-activity-minutes' minutes a cell
;; each (read, edit, run, a hand raised: what it did most then), then its
;; state's glyph and where it is now: the file and line it's in this turn
;; while it works, what it asks you while its hand is raised; otherwise
;; (before its turn's first file, done, at the desk) its state in words, o
;; opening the file it was last in.  One with nothing done in those minutes
;; (at the desk, asleep): its cells all ·, as any idle minute's, then its
;; state in words.  A window too narrow for the words (fewer than
;; `agent-workspace-minimap-words-width' columns left: the crew under
;; treemacs): none, on hover only, more minutes in their place, every lane
;; as many, its state's glyph at the window's edge.  A file two agents
;; change on a line of its own (⚠ ada + ken: FILE).  One column a cell on
;; the screen: a nerd icon in a graphical frame, drawn as large as fits a
;; column; a glyph drawn wider (a font lacking it draws it from another)
;; replaced by its fallback, measured once a frame; the │ at its column
;; whatever comes before it; every line evened and cut to its window's
;; pixels, never past its edge.  Faces only.  As tall as its lines: a lane
;; each, growing as agents come, at most `agent-workspace-minimap-lines'
;; (then the lanes scroll, j/k or the wheel: only the lanes shown are
;; drawn, the window never scrolls); half a line of padding above them and
;; half a line under them (in a terminal, where a line can't be halved, a
;; blank line under them).
;;
;; Drawn again as the agents do things and as a loop turns on or off, a few
;; times a second at most, and once a minute (its cells move on) while a lane
;; has something (a lane of dots doesn't change); only while it's shown: no
;; timer otherwise.  Shown or hidden with m, kept in crew.json's layout.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-look)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace-activity "agent-workspace-activity")
(declare-function agent-workspace--activity-kept "agent-workspace-activity")
(declare-function agent-workspace-activity-lane "agent-workspace-activity")
(declare-function agent-workspace-activity-where "agent-workspace-activity")
(declare-function agent-workspace-conflicts "agent-workspace-activity")
(declare-function agent-workspace--stage-ordered "agent-workspace-favourites")
(declare-function agent-workspace-once-mark "agent-workspace-once")
(declare-function agent-workspace-main-branch "agent-workspace-worktree")
(declare-function agent-workspace-review "agent-workspace-worktree")
(declare-function agent-workspace--pause-text "agent-workspace-pause")
(declare-function agent-workspace--scaling-text "agent-workspace-scaling-act")
(defvar agent-workspace-activity-minutes)

(declare-function agent-ui-even-glyphs "agent-ui-core")
(declare-function agent-ui-blend "agent-ui-core")
(declare-function agent-ui-color "agent-ui-core")
(declare-function agent-ui-background "agent-ui-core")

;; ====== VARIABLES ======

(defcustom agent-workspace-minimap t
  "Non-nil:
a crew's app shows its minimap (under the issue list) until m hides it;
crew.json keeps what you chose."
  :type 'boolean
  :group 'agent-workspace)

(defcustom agent-workspace-minimap-lines 10
  "The most lanes the minimap, and the crew under treemacs, show at once.

The most lanes the minimap, and the crew under treemacs, show at once (an
agent's, a file two agents change): past them the lanes scroll.  Their
header line and padding not counted.  Fewer lanes, they're as tall as they
are."
  :type 'natnum
  :group 'agent-workspace)

(defcustom agent-workspace-minimap-words-width 12
  "The fewest columns a lane shows its agent's words in.

The fewest columns a lane of the minimap, or of the crew under
treemacs, shows its agent's words in (where it is, its state: \"1
command\", \"working\").  With fewer left, it shows none (on hover only):
its strip of minutes grows into their place, its state's glyph at the
window's edge (`agent-workspace--minimap-cells')."
  :type 'natnum
  :group 'agent-workspace)

(defvar agent-workspace-minimap-glyphs
  ;; what   nerd icon                 glyphs
  '((read   "nf-md-magnify"           "≡" "=")
    (edit   "nf-md-pencil"            "+")
    (run    "nf-md-play"              ">")
    (asked  "nf-md-hand_back_right"   "!")
    (none   nil                       "·" "."))
  "A cell's glyphs by what the agent did in its minute: (KIND NERD GLYPH...).
In a graphical frame its nerd icon NERD, drawn as large as fits a column
\(Symbols Nerd Font Mono's are wider: about 0.6 of the text's height);
without it (no nerd-icons, or its font), and in a terminal, the first of
its GLYPHs drawn a column wide there, else its last.")

(defvar agent-workspace--minimap-measured (make-hash-table :test #'eq :weakness 'key)
  "A frame's cells' glyphs, measured there:
\(FONT (KIND GLYPH . FACE)...), FONT what they were measured with.")

(defvar agent-workspace-minimap-mode-map (make-sparse-keymap)
  "Keys in the minimap (set in agent-workspace-keys.el).")

(defvar agent-workspace--minimap-shown (make-hash-table :test #'equal)
  "A project's minimap shown (t) or hidden (:hidden);
else as `agent-workspace-minimap' says.")

(defvar agent-workspace--minimap-timers (make-hash-table :test #'equal)
  "A project's minimap's redraw to come (soon, or at the next minute).")

(defvar-local agent-workspace--minimap-project nil "In the minimap: its project.")

(defvar-local agent-workspace--lanes-top 0
  "In a lanes' window's buffer (the minimap's, the crew's under treemacs):
the first lane it shows (0: the crew's first).  Past
`agent-workspace-minimap-lines' lanes only that many are drawn, from it.")

(defvar-local agent-workspace--lanes-count 0
  "In a lanes' window's buffer: its lanes as last drawn, those not shown too.")

(defvar agent-workspace-lanes-map
  (let ((map (make-sparse-keymap)))
    (dolist (event '(wheel-up wheel-down double-wheel-up double-wheel-down
                     triple-wheel-up triple-wheel-down mouse-4 mouse-5))
      (define-key map (vector event) #'agent-workspace-lanes-wheel))
    map)
  "Keys on a lanes' window's lines, the wheel's:
before smooth scrolling's, which scrolled the window rather than its
lanes.")

(define-derived-mode agent-workspace-minimap-mode special-mode "Minimap"
  "A crew's minimap: what each agent did, minute by minute."
  (setq-local truncate-lines t
              mode-line-format nil
              tab-line-exclude t
              cursor-in-non-selected-windows nil
              header-line-format '(:eval (agent-workspace--minimap-header))))

;; ====== A CREW'S LANES' WINDOW ======
;; The minimap's and the crew's under treemacs (sidebar.el) alike: the
;; minimap's lines, as wide as its window, padded, the cursor on its lane; a
;; side window as tall as they are, its header line and its padding, to the
;; pixel, its height kept.

(defun agent-workspace--lanes (project)
  "How many lanes PROJECT's crew shows at once:
an agent's each, a conflict's each, at most
`agent-workspace-minimap-lines' (then they scroll:
`agent-workspace--lanes-draw'); one line with no agents."
  (max 1 (min agent-workspace-minimap-lines
              (+ (length (agent-workspace-agents project))
                 (length (agent-workspace-conflicts project))))))

(defun agent-workspace--lanes-rows (lines)
  "The rows of a lanes' window LINES tall:
its lines, its header line and its padding (a line: half above, half
under; a terminal's under).  For `display-buffer':
`agent-workspace--lanes-size' makes it exact."
  (+ 2 lines))

(defun agent-workspace--lanes-pads (window)
  "WINDOW's padding, a lanes' window's, in pixels:
\(ABOVE . UNDER), half a line each; in a terminal, where a line can't be
halved, a line under."
  (let ((line (window-default-line-height window)))
    (if (display-graphic-p (window-frame window))
        (cons (/ line 2) (/ line 2))
      (cons 0 line))))

(defun agent-workspace--lanes-pad (pixels &optional last)
  "An empty line PIXELS tall, padding:
a newline that high (`line-height'), in a tiny font (the default one
made it a whole line).  The LAST line, with no newline: a space that
tall, a pixel wide (of no width, a truncated line's first glyph counts
for nothing)."
  (propertize (if last
                  (propertize " " 'display `(space :width (1) :height (,pixels)))
                (propertize "\n" 'face '(:height 0.1) 'line-height pixels))
              'agent-workspace-lanes-pad t))

(defun agent-workspace--above-p (above window)
  "Non-nil if ABOVE is a window of WINDOW's column, above it."
  (and (window-live-p above) (not (eq above window))
       (eq (window-parent above) (window-parent window))
       (< (nth 1 (window-pixel-edges above)) (nth 1 (window-pixel-edges window)))))

(defun agent-workspace--resize-against (window delta above)
  "WINDOW DELTA pixels taller (shorter if negative), ABOVE giving or taking it.
ABOVE, a window of its column above it (treemacs's): the windows between
keep their height, each border between moved by DELTA, top down (taller)
or bottom up (shorter).  As much as ABOVE can give, or WINDOW give back."
  (let* ((between (let (windows (next (window-next-sibling above)))
                    (while (and next (not (eq next window)))
                      (push next windows)
                      (setq next (window-next-sibling next)))
                    (nreverse windows)))
         (delta (if (> delta 0)
                    (- (window-resizable above (- delta) nil nil t))
                  (window-resizable window delta nil 'safe t)))
         (edges (cons above between)))
    (unless (zerop delta)
      (dolist (other between) (window-preserve-size other nil nil))
      ;; As small as a lanes' window may be (`window-resize''s `safe').
      (let ((window-min-height window-safe-min-height))
        (dolist (edge (if (> delta 0) edges (reverse edges)))
          (adjust-window-trailing-edge edge (- delta) nil t)))
      (dolist (other between) (window-preserve-size other nil t)))))

(defun agent-workspace--lanes-size (window lines &optional against)
  "WINDOW, a lanes' window, as tall as LINES, its header line and padding.

WINDOW, a lanes' window, as tall as LINES, its header line and padding,
to the pixel: in whole lines a window divider (a pixel) cut its
last line, and the cursor there scrolled the lanes.  Smaller, under
`window-min-height' if it needs (one agent's: 3 lines of 4), as
`display-buffer''s `window-height' makes it; taller, what the window above it
can give at most.  AGAINST, a window of its column (treemacs's, over it
under treemacs): that one gives what it gains and takes what it frees,
the windows between keeping their height.  Its height kept as it is then
\(`window-preserve-size'): a window resized beside it doesn't take it."
  (let* ((window-resize-pixelwise t)
         (pads (agent-workspace--lanes-pads window))
         (want (+ (window-header-line-height window)
                  (car pads)
                  (* lines (window-default-line-height window))
                  (cdr pads)
                  (window-mode-line-height window)
                  (window-scroll-bar-height window)
                  (window-bottom-divider-width window)))
         (delta (- want (window-pixel-height window))))
    (unless (zerop delta)
      ;; Its own kept height let go while it's resized.
      (window-preserve-size window nil nil)
      (if (agent-workspace--above-p against window)
          (agent-workspace--resize-against window delta against)
        (let ((ignore (and (< delta 0) 'safe)))
          (setq delta (window-resizable window delta nil ignore t))
          (unless (zerop delta)
            (window-resize window delta nil ignore t)))))
    (unless (eql (window-preserved-size window) (window-pixel-height window))
      (window-preserve-size window nil t))))

(defun agent-workspace--lanes-key (text &optional pos)
  "The agent, or the conflict, whose lane TEXT is (a string).

The agent, or the conflict, whose lane TEXT is (a string), or the line
at POS is in the current buffer (TEXT nil; default point), or nil."
  (let ((pos (if text 0 (save-excursion (goto-char (or pos (point))) (line-beginning-position)))))
    (or (get-text-property pos 'agent-workspace-minimap-agent text)
        (get-text-property pos 'agent-workspace-minimap-conflict text))))

(defun agent-workspace--lanes-width (window)
  "The columns of a lanes' WINDOW's lines:
as wide as it, a column short (none on its edge), 12 at least."
  (max 12 (1- (window-body-width window))))

(defun agent-workspace--lanes-draw (window project &optional lane)
  "PROJECT's minimap's lines (`agent-workspace--minimap-parts')
drawn in WINDOW's buffer (the current one), a lanes' window's: as wide
as it (a column short: none on its edge), its glyphs measured in its
frame; padded, half a line above them and half a line under them, each
an empty line that tall (a terminal's line under them the empty one
after their last newline).  Past `agent-workspace-minimap-lines' lanes,
only that many, from `agent-workspace--lanes-top': the lanes scroll,
never the window (it scrolled its padding off with them).  The cursor on
LANE (from 0: the crew's first) if given, else on the lane of the agent
or conflict it was on, else on the line it was on, off the padding; its
lane drawn: where it is, returned.  The wheel on them scrolls them
\(`agent-workspace-lanes-wheel')."
  (let* ((pos (window-point window))
         (key (agent-workspace--lanes-key nil pos))
         (line (line-number-at-pos pos))
         (parts (with-selected-frame (window-frame window)
                  (agent-workspace--minimap-parts project (agent-workspace--lanes-width window))))
         (lanes (car parts))
         (shown (min (length lanes) agent-workspace-minimap-lines))
         (lane (cond ((null lanes) nil)
                     (lane (max 0 (min lane (1- (length lanes)))))
                     (key (seq-position lanes key (lambda (text key)
                                                    (let ((its (agent-workspace--lanes-key text)))
                                                      ;; An agent the same one, a conflict an
                                                      ;; equal one.
                                                      (or (eq its key) (and (consp its) (equal its key)))))))))
         (top (max 0 (min agent-workspace--lanes-top (- (length lanes) shown))))
         (pads (agent-workspace--lanes-pads window))
         (inhibit-read-only t)
         first)
    ;; Its lane among those drawn.
    (when lane
      (setq top (max (min top lane) (- lane (1- shown)))))
    (setq agent-workspace--lanes-top top
          agent-workspace--lanes-count (length lanes))
    (erase-buffer)
    (unless (zerop (car pads))
      (insert (agent-workspace--lanes-pad (car pads))))
    (setq first (point))
    (insert (string-join (append (seq-subseq lanes top (+ top shown)) (cdr parts)) "\n") "\n")
    (when (display-graphic-p (window-frame window))
      (insert (agent-workspace--lanes-pad (cdr pads) t)))
    (put-text-property (point-min) (point-max) 'keymap agent-workspace-lanes-map)
    (if lane
        (progn (goto-char first)
               (forward-line (- lane top)))
      (goto-char (point-min))
      (forward-line (1- line)))
    (when (or (get-text-property (line-beginning-position) 'agent-workspace-lanes-pad)
              (and (eobp) (bolp)))
      (goto-char first))
    (point)))

(defun agent-workspace--lanes-at ()
  "In a lanes' window's buffer:
the lane the cursor is on (from 0: the crew's first), or nil (no agents
yet, the padding)."
  (when (agent-workspace--lanes-key nil)
    (save-excursion
      (beginning-of-line)
      (let ((n 0))
        (while (and (zerop (forward-line -1)) (agent-workspace--lanes-key nil))
          (setq n (1+ n)))
        (+ agent-workspace--lanes-top n)))))

(defun agent-workspace--lanes-shown ()
  "In a lanes' window's buffer: how many lanes it draws at once."
  (min agent-workspace--lanes-count agent-workspace-minimap-lines))

(defun agent-workspace--lanes-goto (lane)
  "In a lanes' window's buffer:
the cursor on LANE (from 0: the crew's first), drawn."
  (goto-char (point-min))
  (when (get-text-property (point) 'agent-workspace-lanes-pad)
    (forward-line 1))
  (forward-line (- lane agent-workspace--lanes-top)))

(defun agent-workspace--lanes-redraw (window lane)
  "WINDOW's lanes drawn again, the cursor on LANE (scrolled to):
the minimap's or the crew's under treemacs."
  (with-current-buffer (window-buffer window)
    (let ((project (or agent-workspace--minimap-project
                       (bound-and-true-p agent-workspace--sidebar-project))))
      (when project
        (agent-workspace--in-drawing-frame
          (let ((point (agent-workspace--lanes-draw window project lane)))
            (dolist (shown (get-buffer-window-list (current-buffer) nil t))
              (set-window-point shown point)
              (set-window-start shown (point-min) t))))))))

(defun agent-workspace-lanes-wheel (event)
  "The wheel on a lanes' window (EVENT): its lanes scrolled, a lane a notch."
  (interactive "e")
  (let* ((window (posn-window (event-start event)))
         (down (memq (event-basic-type event) '(wheel-down mouse-5))))
    (when (window-live-p window)
      (with-current-buffer (window-buffer window)
        (let* ((top agent-workspace--lanes-top)
               (at (with-selected-window window (agent-workspace--lanes-at)))
               (shown (agent-workspace--lanes-shown))
               (new (max 0 (min (- agent-workspace--lanes-count shown) (+ top (if down 1 -1))))))
          (unless (= new top)
            (setq agent-workspace--lanes-top new)
            ;; The cursor kept on its lane while it's drawn, else on the
            ;; nearest that is.
            (agent-workspace--lanes-redraw
             window (and at (max new (min at (+ new shown -1)))))))))))

;; ====== ITS BUFFER, ITS WINDOW ======

(defun agent-workspace--minimap-buffer (project)
  "PROJECT's minimap (made the first time)."
  (let ((root (agent-workspace--root project)))
    (or (seq-find (lambda (buffer) (equal (buffer-local-value 'agent-workspace--minimap-project buffer) root))
                  (agent-workspace--app-buffers project))
        (with-current-buffer (generate-new-buffer
                              (format "*minimap · %s*" (file-name-nondirectory (directory-file-name root))))
          (agent-workspace-minimap-mode)
          (setq agent-workspace--minimap-project root
                default-directory root)
          (agent-workspace--app-buffer-add project (current-buffer))
          (current-buffer)))))

(defun agent-workspace-minimap-shown-p (project)
  "Non-nil if PROJECT's app shows its minimap (see `agent-workspace-minimap')."
  (pcase (gethash (agent-workspace--root project) agent-workspace--minimap-shown)
    ('nil agent-workspace-minimap)
    (:hidden nil)
    (_ t)))

(defun agent-workspace--minimap-set (project shown)
  "PROJECT's minimap SHOWN or not."
  (puthash (agent-workspace--root project) (if shown t :hidden) agent-workspace--minimap-shown))

(defun agent-workspace--minimap-window (project)
  "The window showing PROJECT's minimap in its app, or nil."
  (when-let* ((app (agent-workspace--app project))
              ((agent-workspace--shown-p app))
              (buffer (seq-find (lambda (buffer)
                                  (equal (buffer-local-value 'agent-workspace--minimap-project buffer)
                                         (agent-workspace--root project)))
                                (agent-workspace--app-buffers project))))
    (get-buffer-window buffer (agent-workspace--app-frame app))))

(defun agent-workspace--minimap-height (project)
  "PROJECT's minimap's rows (`agent-workspace--lanes-rows')."
  (agent-workspace--lanes-rows (agent-workspace--lanes project)))

(defun agent-workspace--minimap-size (window project)
  "WINDOW, PROJECT's minimap's, as tall as its lines.

WINDOW, PROJECT's minimap's, as tall as its lines
\(`agent-workspace--lanes-size'): what the issue list above it can give at
most."
  (agent-workspace--lanes-size window (agent-workspace--lanes project)))

(defun agent-workspace--minimap-place (app)
  "APP's minimap under its issue list, if it's shown and there's room for it.

APP's minimap under its issue list, if it's shown and there's room for it
\(twice its height), as tall as its lines: drawn.  Called as APP is laid
out."
  (let ((project (agent-workspace--app-project app)))
    (when (and (agent-workspace-minimap-shown-p project)
               (>= (window-total-height (frame-root-window)) (* 2 (agent-workspace--minimap-height project))))
      (when-let* ((window (display-buffer-in-side-window
                           (agent-workspace--minimap-buffer project)
                           `((side . left) (slot . 2) (window-height . ,(agent-workspace--minimap-height project))
                             (dedicated . t) (preserve-size . (nil . t))
                             (window-parameters . ((no-delete-other-windows . t)
                                                   (mode-line-format . none) (tab-line-format . none)))))))
        (set-window-fringes window 0 0)
        (agent-workspace--minimap-size window project)
        (agent-workspace--minimap-draw project)))))

;; ====== ITS LINES ======

(defun agent-workspace--minimap-nerd (name face)
  "The nerd icon NAME as large as fits a column of the selected frame.

The nerd icon NAME as large as fits a column of the selected frame, in
FACE too (its cell's: bold): (ICON . ICON-FACE), ICON-FACE its family and
height, (:family \"Symbols Nerd Font Mono\" :height 0.61) for an icon 13
pixels wide at the text's height and a column of 8.  nil in a terminal,
without the icon (`agent-workspace--nerd'), or with none a column wide
at half the text's height."
  (when-let* (((display-graphic-p))
              (icon (agent-workspace--nerd name)))
    (let* ((family (agent-workspace--nerd-family))
           (column (frame-char-width))
           (width (lambda (height)
                    (string-pixel-width (propertize icon 'face (list (list :family family :height height) face)))))
           (height (min 1.0 (/ (floor (* 100 column) (max 1 (funcall width 1.0))) 100.0))))
      ;; Its width not the height's exactly (a font's sizes are whole
      ;; pixels): smaller until it fits.
      (while (and (>= height 0.5) (> (funcall width height) column))
        (setq height (- height 0.05)))
      (when (>= height 0.5)
        (cons icon (list :family family :height height))))))

(defun agent-workspace--minimap-glyph (kind)
  "KIND's glyph for a cell in the selected frame: (GLYPH . FACE).

KIND's glyph for a cell in the selected frame: (GLYPH . FACE).  In a
graphical frame its nerd icon in `agent-workspace-minimap-glyphs', as
large as fits a column (`agent-workspace--minimap-nerd'), FACE its family
and height.  Else the first of its glyphs drawn as wide as a column
there, else its last, FACE nil.  Bold, as its cell, for an edit or a hand
raised.  Measured once a frame, again when its font changes; in a
terminal, where a glyph is its cell (a pixel a column), its first."
  (let* ((entry (alist-get kind agent-workspace-minimap-glyphs))
         (font (list (frame-char-width) (face-font 'default) agent-workspace-minimap-glyphs))
         (measured (gethash (selected-frame) agent-workspace--minimap-measured)))
    (unless (equal (car measured) font)
      (setq measured (puthash (selected-frame) (list font) agent-workspace--minimap-measured)))
    (or (alist-get kind (cdr measured))
        (let* ((face (if (memq kind '(edit asked)) 'bold 'default))
               (glyph (or (agent-workspace--minimap-nerd (car entry) face)
                          (list (or (seq-find (lambda (glyph)
                                                (= (string-pixel-width (propertize glyph 'face face))
                                                   (frame-char-width)))
                                              (cdr entry))
                                    (car (last (cdr entry))))))))
          (setcdr measured (cons (cons kind glyph) (cdr measured)))
          glyph))))

(defun agent-workspace--minimap-cell (agent kinds)
  "AGENT's cell for a minute it did KINDS in, the kind it did most first.
What it did most (a hand raised whatever else): a glyph, in its colour
\(read dimmer, edit bold), a hand raised in the warning face."
  (let* ((kind (if (memq 'asked kinds) 'asked (car kinds)))
         (glyph (agent-workspace--minimap-glyph (or kind 'none)))
         (fg (agent-workspace--fg agent)))
    (propertize (car glyph) 'face
                (append (and (cdr glyph) (list (cdr glyph)))
                        (pcase kind
                          ('nil '(shadow))
                          ('asked '(warning bold))
                          ('edit (list fg 'bold))
                          ('run (list fg))
                          ('read (list (if (fboundp 'agent-ui-blend)
                                           (list :foreground (agent-ui-blend (agent-ui-background)
                                                                             (plist-get fg :foreground) 0.6))
                                         fg))))))))

(defun agent-workspace--minimap-fit (line width)
  "LINE, a line of the minimap, its glyphs evened (`agent-ui-even-glyphs')
and cut to WIDTH columns' pixels, … where cut: never past its window's
edge (no $ there), however wide a glyph is drawn.  In a terminal a pixel is
a column."
  (let ((line (if (fboundp 'agent-ui-even-glyphs) (agent-ui-even-glyphs line) line))
        (pixels (* width (frame-char-width))))
    (if (<= (string-pixel-width line) pixels)
        line
      ;; The most of it that fits with … after it.
      (let ((low 0) (high (1- (length line))))
        (while (< low high)
          (let ((mid (/ (+ low high 1) 2)))
            (if (<= (string-pixel-width (concat (substring line 0 mid) "…")) pixels)
                (setq low mid)
              (setq high (1- mid)))))
        (concat (substring line 0 low) "…")))))

(defun agent-workspace--minimap-who (agent)
  "AGENT's avatar, its role's icon, then ↻ while it loops.

AGENT's avatar, its role's icon (`agent-workspace-role-glyph', as on its
line), then ↻ while it loops (`agent-workspace-glyphs'' loop), two
columns each, two blank ones for an agent that doesn't loop: the icon and
↻ in its colour, dimmed while it is, as its avatar (not shadow: hard to
read on the minimap's background); its name and role on hover, \"ada ·
scribe\", what a loop does on the ↻ (`agent-workspace--loop-echo').
Made for one job, a ➀ in the ↻'s place (`agent-workspace-once-mark').
Held behind the main branch at rest, a ⚠ in the icon's place
\(`agent-workspace-held-mark'), why on hover."
  (let* ((face (if (and (agent-workspace-dim-p agent) (fboundp 'agent-ui-blend))
                   (list :foreground (agent-ui-blend (agent-ui-background)
                                                     (agent-ui-color (agent-workspace-agent-face agent)) 0.4))
                 (agent-workspace--fg agent)))
         (who (format "%s · %s" (agent-workspace-agent-name agent) (agent-workspace-agent-role agent)))
         (held (agent-workspace-held-mark agent who)))
    (concat (propertize (concat (agent-workspace-agent-avatar agent) " ") 'help-echo who)
            ;; In the icon's two columns, and the ↻'s looping or not: every
            ;; lane's cells in the same ones.
            (if held
                (concat held (propertize " " 'help-echo (get-text-property 0 'help-echo held)))
              (propertize (agent-workspace-role-glyph agent face) 'help-echo who))
            (cond ((agent-workspace-agent-loop agent)
                   (propertize (agent-workspace-glyph 'loop face) 'help-echo agent-workspace--loop-echo))
                  ;; Made for one job, it never loops: its mark there.
                  ((agent-workspace-once-mark agent face))
                  (t "  ")))))

(defun agent-workspace--minimap-where (agent width)
  "Where AGENT is now, WIDTH columns at most:
working, the file and line it's in this turn
\(`agent-workspace-activity-where', the file cut on the left); its hand
raised, what it asks you; else (no file yet this turn, done, at the
desk...) its state in words, dimmed: waiting, what on, after its glyph
\(\"2 commands\")."
  (let ((location (agent-workspace-activity-where agent))
        (state (agent-workspace-agent-state agent)))
    (cond
     ((eq state 'hand)
      (agent-workspace--fit (propertize (agent-workspace-state-text agent) 'face 'warning) width))
     ((and location (eq state 'working))
      (let* ((line (and (cdr location) (propertize (format ":%s" (cdr location)) 'face 'shadow)))
             (room (- width (if line (string-width line) 0)))
             (file (car location)))
        (concat (if (> (string-width file) room)
                    (concat "…" (substring file (- (length file) (max 0 (1- room)))))
                  file)
                (or line ""))))
     (t (agent-workspace--fit (propertize (if (eq state 'waiting)
                                              (agent-workspace-state-words agent)
                                            (agent-workspace-state-text agent))
                                          'face 'shadow)
                              width)))))

(defun agent-workspace--minimap-cells (width)
  "A lane's minutes and its words' columns, the lane WIDTH columns wide.

A lane's minutes and its words' columns, the lane WIDTH columns wide:
\(CELLS . WORDS).  A lane is its avatar, role's icon and ↻ or blanks (8
columns), a cell a minute, │ between spaces and its state's glyph (5),
then a space and its words.  `agent-workspace-activity-minutes' cells
and the columns left for the words; fewer left than
`agent-workspace-minimap-words-width', no words (WORDS nil), its cells
as many as fit, its state's glyph at its end.  The same for every lane of
a width: their │ in a column.  80 columns: (15 . 51); 33: (20)."
  (let ((words (- width 8 agent-workspace-activity-minutes 5 1)))
    (if (>= words agent-workspace-minimap-words-width)
        (cons agent-workspace-activity-minutes words)
      (list (max 1 (- width 8 5))))))

(defun agent-workspace--minimap-lane (agent width &optional now)
  "AGENT's line, WIDTH columns:
avatar, role's icon and ↻ while it loops, its minutes up to NOW (a
minute with nothing done ·, all of them for a quiet agent: its name only
on hover), │ at the lanes' column (a space aligned to it: a cell a pixel
off can't move it), its state's glyph, where it is (or its state in
words); fitted to WIDTH columns on the screen.  Too narrow for where it is
\(`agent-workspace--minimap-cells'): more minutes, its state's glyph at
its end, where it is on hover there, its name and role on its avatar's."
  (pcase-let* ((`(,cells . ,words) (agent-workspace--minimap-cells width))
               (who (concat " " (agent-workspace--minimap-who agent)))
               (tail (concat (mapconcat (lambda (kinds) (agent-workspace--minimap-cell agent kinds))
                                        (agent-workspace-activity-lane agent now cells) "")
                             (propertize " " 'display `(space :align-to ,(+ (string-width who) cells 1)))
                             (propertize "│" 'face 'shadow) " "
                             (agent-workspace-state-glyph agent))))
    (propertize (agent-workspace--minimap-fit
                 (concat who
                         (if words
                             (concat tail " " (agent-workspace--minimap-where agent words))
                           (propertize tail 'help-echo (substring-no-properties
                                                        (agent-workspace--minimap-where
                                                         agent most-positive-fixnum)))))
                 width)
                'agent-workspace-minimap-agent agent)))

(defun agent-workspace--minimap-busy-p (project)
  "Non-nil if a lane of PROJECT's crew has something in it:
an agent did something in the minutes its longest lane shows
\(`agent-workspace--activity-kept': a narrow one's), its cells moving on
as minutes pass (a lane of dots doesn't change)."
  (seq-some (lambda (agent)
              (seq-some #'identity (agent-workspace-activity-lane agent nil (agent-workspace--activity-kept))))
            (agent-workspace-agents project)))

(defun agent-workspace--minimap-conflict (conflict width)
  "CONFLICT (FILE AGENT...), a file several agents change: its line.
WIDTH wide."
  (propertize
   (agent-workspace--minimap-fit
    (concat " " (propertize "⚠" 'face 'warning) " "
            (mapconcat #'agent-workspace-agent-name-text (cdr conflict) (propertize " + " 'face 'shadow))
            (propertize ": " 'face 'shadow)
            (propertize (car conflict) 'face 'warning))
    width)
   'agent-workspace-minimap-conflict conflict))

(defun agent-workspace--minimap-header ()
  "The minimap's header line: its lanes' minutes, where now over their words.
Too narrow for their words, the minutes they show instead, no where now
\(`agent-workspace--minimap-cells').  Its crew paused: that, in their
place; a click on it resumes the crew, asked first.  Its crew scaled: ⇅
and its agents of their limit, after CREW or the pause; too narrow for it
all, where now goes, then the minutes (the pause's own words, paused)."
  (when agent-workspace--minimap-project
    (let* ((project agent-workspace--minimap-project)
           (pause (agent-workspace--pause-text project t))
           (scaling (agent-workspace--scaling-text project))
           (cells (agent-workspace--minimap-cells (agent-workspace--lanes-width (selected-window))))
           (crew (concat " " (propertize "CREW" 'face 'bold)))
           (minutes (propertize (format "  %d minutes" (car cells)) 'face 'shadow))
           (where (if (cdr cells) (concat (propertize "where now" 'face 'shadow) " ") "")))
      (agent-workspace--percent-escaped
       (agent-workspace--at-right-first
        (cond ((and pause scaling)
               (list (list (concat crew " " pause "  " scaling))
                     (list (concat crew " " (agent-workspace--pause-text project t t) "  " scaling))))
              (pause (list (list (concat crew " " pause))))
              (scaling (list (cons (concat crew " " scaling minutes) where)
                             (list (concat crew " " scaling minutes))
                             (list (concat crew " " scaling))))
              (t (list (cons (concat crew minutes) where))))
        (window-total-width))))))

(defun agent-workspace--minimap-parts (project width &optional now)
  "PROJECT's minimap, WIDTH columns, up to NOW:
\(LANES . UNDER), its lanes (an agent's, a conflict's) and the lines
under them: none, a line saying so with no agents."
  (let ((agents (agent-workspace--stage-ordered project))
        (conflicts (agent-workspace-conflicts project)))
    ;; Every agent a lane, in the stage's order (its favourites first), its
    ;; cells (a quiet one's all ·).
    (cons (append (mapcar (lambda (agent) (agent-workspace--minimap-lane agent width now)) agents)
                  (mapcar (lambda (conflict) (agent-workspace--minimap-conflict conflict width)) conflicts))
          (unless agents
            (list (propertize "  No agents yet." 'face 'shadow))))))

(defun agent-workspace-minimap-text (project width &optional now)
  "PROJECT's minimap, WIDTH columns, up to NOW:
its lines, every lane's (`agent-workspace--minimap-parts')."
  (let ((parts (agent-workspace--minimap-parts project width now)))
    (append (car parts) (cdr parts))))

;; ====== DRAWING IT ======

(defun agent-workspace--minimap-draw (project)
  "PROJECT's minimap drawn again, if it's shown (`agent-workspace--lanes-draw':
padded, the cursor on its lane); drawn again at the next minute while a
lane has something.  Its role files checked once a second at most
\(`agent-workspace--roles-checked')."
  (agent-workspace--minimap-cancel project)
  (when-let* ((window (agent-workspace--minimap-window project)))
    (with-current-buffer (window-buffer window)
      (agent-workspace--in-drawing-frame
        (set-window-point window (agent-workspace--lanes-draw window project))
        (set-window-start window (point-min) t)))
    ;; As tall as its lines: an agent come or gone. The app's own change, not
    ;; a border dragged; while it's being laid out (its sizes not taken yet),
    ;; placing it did it.
    (agent-workspace--resize-own (window-frame window)
                                 (lambda () (agent-workspace--minimap-size window project)))
    (when (agent-workspace--minimap-busy-p project)
      (agent-workspace--minimap-later project (- 60.5 (mod (float-time) 60))))))

(defun agent-workspace--minimap-cancel (project)
  "PROJECT's minimap's redraw to come, cancelled."
  (let ((key (agent-workspace--root project)))
    (when-let* ((timer (gethash key agent-workspace--minimap-timers)))
      (cancel-timer timer))
    (remhash key agent-workspace--minimap-timers)))

(defun agent-workspace--minimap-later (project seconds)
  "PROJECT's minimap drawn again in SECONDS, unless a redraw comes first."
  (let ((key (agent-workspace--root project)))
    (unless (gethash key agent-workspace--minimap-timers)
      (puthash key (run-at-time seconds nil #'agent-workspace--minimap-draw key)
               agent-workspace--minimap-timers))))

(defun agent-workspace--minimap-soon (project)
  "PROJECT's minimap drawn again in a moment (a burst of activity: once).

PROJECT's minimap drawn again in a moment (a burst of activity: once), if
it's shown."
  (when (agent-workspace--minimap-window project)
    (let* ((key (agent-workspace--root project))
           (timer (gethash key agent-workspace--minimap-timers)))
      ;; A redraw at the next minute brought forward.
      (when (and timer (> (- (timer-until timer (current-time))) 0.25))
        (cancel-timer timer)
        (remhash key agent-workspace--minimap-timers))
      (agent-workspace--minimap-later project 0.25))))

(defun agent-workspace--minimap-changed-h (agent what)
  "AGENT did something, or its state changed (WHAT):
its minimap drawn again soon.  In `agent-workspace-change-functions'."
  (when (memq what '(activity state created forgotten renamed colour role favourite held loop closed))
    (agent-workspace--minimap-soon (agent-workspace-agent-project agent))))


;; ====== ITS COMMANDS ======

(defun agent-workspace-minimap-toggle ()
  "Show or hide the crew's minimap, under the issue list (m);
in a frame too low for it, not shown, saying so."
  (interactive)
  (let* ((app (agent-workspace--here-or-error))
         (project (agent-workspace--app-project app))
         (shown (not (agent-workspace-minimap-shown-p project)))
         (rows (window-total-height (frame-root-window))))
    (when (and shown (< rows (* 2 (agent-workspace--minimap-height project))))
      (user-error "No room for the minimap: it needs %d rows, the frame has %d"
                  (* 2 (agent-workspace--minimap-height project)) rows))
    (agent-workspace--minimap-set project shown)
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
    (agent-workspace-layout app)
    (message (if shown "The minimap: m hides it" "The minimap hidden: m shows it"))))

(defun agent-workspace--minimap-at ()
  "The lane's agent or the conflict at point: (agent . AGENT), (conflict .
\(FILE AGENT...)), or a user error."
  (or (when-let* ((agent (get-text-property (point) 'agent-workspace-minimap-agent)))
        (cons 'agent agent))
      (when-let* ((conflict (get-text-property (point) 'agent-workspace-minimap-conflict)))
        (cons 'conflict conflict))
      (user-error "No agent on this line")))

(defun agent-workspace-minimap-next (&optional n)
  "The next line with an agent or a conflict (N: that many; back if negative).

The next line with an agent or a conflict (N: that many; back if
negative), its lanes scrolled to it (past
`agent-workspace-minimap-lines')."
  (interactive "p")
  (let* ((n (or n 1))
         (at (agent-workspace--lanes-at))
         (top agent-workspace--lanes-top)
         (shown (agent-workspace--lanes-shown))
         (from (cond (at)
                     ;; On the padding above them: on to the first.
                     ((save-excursion (beginning-of-line) (bobp)) (and (> n 0) (1- top)))
                     ;; Under them (the padding): back to the last.
                     ((< n 0) (+ top shown))))
         (to (and from (> shown 0) (max 0 (min (1- agent-workspace--lanes-count) (+ from n))))))
    (cond
     ((or (null to) (eql to at)))
     ((and (>= to top) (< to (+ top shown)))
      (agent-workspace--lanes-goto to))
     ((when-let* ((window (if (eq (window-buffer) (current-buffer))
                              (selected-window)
                            (get-buffer-window (current-buffer) t))))
        (agent-workspace--lanes-redraw window to))))))

(defun agent-workspace-minimap-previous (&optional n)
  "The previous line with an agent or a conflict (N: that many back)."
  (interactive "p")
  (agent-workspace-minimap-next (- (or n 1))))

(defun agent-workspace-minimap-select ()
  "The lane's agent selected, its pane open, the cursor in it;
on a conflict, both agents' changes to its file."
  (interactive)
  (pcase (agent-workspace--minimap-at)
    (`(agent . ,agent) (agent-workspace-select agent t))
    (`(conflict . ,conflict) (agent-workspace-minimap-conflict-diff conflict))))

(defun agent-workspace-minimap-open ()
  "The file the lane's agent is in, or was last in (its turn over).

The file the lane's agent is in, or was last in (its turn over), in its
worktree, at its line (where you came from: the app left, the crew going
on)."
  (interactive)
  (pcase (agent-workspace--minimap-at)
    (`(agent . ,agent)
     (let* ((location (or (plist-get (agent-workspace-activity agent) :location)
                          (user-error "%s is in no file yet" (agent-workspace-agent-name agent))))
            (file (expand-file-name (car location) (agent-workspace-agent-worktree agent))))
       (unless (file-exists-p file)
         (user-error "No %s in %s's worktree" (car location) (agent-workspace-agent-name agent)))
       (pop-to-buffer (find-file-noselect file))
       (when (cdr location)
         (goto-char (point-min))
         (forward-line (1- (cdr location))))))
    (`(conflict . ,conflict)
     (let ((agent (car (cdr conflict))))
       (pop-to-buffer (find-file-noselect (expand-file-name (car conflict) (agent-workspace-agent-worktree agent))))))))

(defun agent-workspace-minimap-diff ()
  "The lane's agent's branch's changes;
on a conflict, both agents' changes to its file."
  (interactive)
  (pcase (agent-workspace--minimap-at)
    (`(agent . ,agent)
     (when (agent-workspace-frame-p) (agent-workspace-leave t))
     (agent-workspace-review agent))
    (`(conflict . ,conflict) (agent-workspace-minimap-conflict-diff conflict))))

(defun agent-workspace-minimap-conflict-diff (conflict)
  "CONFLICT's agents' changes to its file.

CONFLICT's agents' changes to its file, each against the main checkout's
branch (what each would merge), one after the other in a diff buffer."
  (let* ((file (car conflict))
         (agents (cdr conflict))
         (project (agent-workspace-agent-project (car agents)))
         (main (agent-workspace-main-branch project))
         (buffer (get-buffer-create (format "*%s: %s*" (mapconcat #'agent-workspace-agent-name agents " + ") file))))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (dolist (agent agents)
          (insert (format "# %s (%s)\n" (agent-workspace-agent-name agent) (agent-workspace-agent-branch agent)))
          (let ((default-directory (agent-workspace-agent-worktree agent)))
            (call-process "git" nil t nil "diff" "--merge-base" main "--" file))
          (insert "\n"))
        (diff-mode)
        (setq buffer-read-only t)
        (goto-char (point-min))))
    (when (agent-workspace-frame-p) (agent-workspace-leave t))
    (pop-to-buffer buffer)))

(provide 'agent-workspace-minimap)

;;; agent-workspace-minimap.el ends here
