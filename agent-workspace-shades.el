;;; agent-workspace-shades.el --- The agents' colours, in shades for the theme  -*- lexical-binding: t; -*-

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

;; The 13 colours of the agent workspace's own (orange to brown) and the
;; coordinator's grey, each in the shade nearest its fixed one
;; (`agent-workspace--fixed-colours') that can be read on the theme's
;; background and told apart from the theme's 8 ANSI colours and the others.
;; Fixed ones can't be, in every theme: modus-vivendi's magenta is our pink.
;;
;; A shade is its face's default spec: a theme's own setting of the face, or
;; yours, wins.  With 256 colours or fewer the fixed ones stay: they were
;; chosen to differ there.
;;
;; What's worked out is kept in a file, by what it was worked out from: a
;; theme's once, not in each session.  As the package's parts load, only what
;; the file has is used; what it hasn't is worked out once Emacs is idle.

;;; Code:

(require 'ansi-color)
(require 'cl-lib)
(require 'color)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace-core)

(declare-function agent-workspace--theme-draw-all "agent-workspace-app-theme")
(declare-function doom-color "ext:doom-themes")

(defconst agent-workspace--shades-method 1
  "The way shades are worked out: one more when it changes.
Those kept in the file are then worked out again.")

(defconst agent-workspace--shades-apart 10
  "How far apart two colours are at least (CIEDE2000), to be told apart.")

(defconst agent-workspace--shades-kept 40
  "How many themes' shades the file keeps, the last worked out first.")

(defvar agent-workspace--shades-timer nil
  "The shades to be worked out once Emacs is idle: its timer.")

;; ====== COLOURS ======
;; A colour here is (HEX LAB LUMINANCE): what comparing it takes, worked out
;; once.

(defun agent-workspace--shades-colour (colour &optional frame)
  "COLOUR, a name or a hex, as (HEX LAB LUMINANCE) on FRAME, or nil.
nil if it isn't a colour (\"unspecified-fg\")."
  ;; A hex as it is: a terminal's `color-name-to-rgb' gives its nearest.
  (when-let* (((stringp colour))
              (values (or (color-values-from-color-spec colour) (color-values colour frame)))
              (rgb (mapcar (lambda (part) (/ part 65535.0)) values))
              (xyz (apply #'color-srgb-to-xyz rgb)))
    (list (apply #'color-rgb-to-hex (append rgb '(2))) (apply #'color-xyz-to-lab xyz) (nth 1 xyz))))

(defun agent-workspace--shades-lch (colour)
  "COLOUR's lightness, chroma and hue (in degrees, 0 to 360)."
  (pcase-let ((`(,l ,c ,h) (apply #'color-lab-to-lch (nth 1 colour))))
    (list l c (mod (radians-to-degrees h) 360))))

(defun agent-workspace--shades-of (l c h)
  "The colour of lightness L, chroma C and hue H (degrees), or nil.
nil if a screen can't show it."
  (let ((rgb (apply #'color-lab-to-srgb (color-lch-to-lab l c (degrees-to-radians h)))))
    (when (seq-every-p (lambda (part) (<= -0.002 part 1.002)) rgb)
      (agent-workspace--shades-colour
       (apply #'color-rgb-to-hex (append (mapcar #'color-clamp rgb) '(2)))))))

(defun agent-workspace--shades-hue-distance (a b)
  "The degrees between the hues of the colours A and B, 0 to 180."
  (let ((apart (abs (- (nth 2 (agent-workspace--shades-lch a)) (nth 2 (agent-workspace--shades-lch b))))))
    (min apart (- 360 apart))))

(defun agent-workspace--shades-distance (a b)
  "How far apart the colours A and B look (CIEDE2000)."
  (color-cie-de2000 (nth 1 a) (nth 1 b)))

(defun agent-workspace--shades-readable-p (colour background)
  "Non-nil if text in COLOUR can be read on BACKGROUND.
A contrast of 3 on a dark one, 4.5 on a light one, as
`agent-workspace--readable'."
  (let ((a (nth 2 colour)) (b (nth 2 background)))
    (>= (/ (+ (max a b) 0.05) (+ (min a b) 0.05))
        (if (agent-workspace--shades-dark-p background) 3 4.5))))

(defun agent-workspace--shades-dark-p (colour)
  "Non-nil if COLOUR, a background, is dark."
  (color-dark-p (mapcar (lambda (part) (/ part 65535.0)) (color-values-from-color-spec (car colour)))))

;; ====== WORKED OUT ======

(defun agent-workspace--shades-near (home grey)
  "The shades near HOME that a screen can show, (DISTANCE . COLOUR) each.
The nearest first.  Its lightness changed, its chroma, and its hue by 14
degrees at most; GREY: its lightness alone."
  (pcase-let ((`(,l ,c ,h) (agent-workspace--shades-lch home)))
    (sort (cl-loop with start = (cons 0 home)
                   for dl in (if grey (number-sequence -44 44 2) '(0 -5 5 -10 10 -16 16 -24 24 -32 32))
                   when (<= 5 (+ l dl) 98)
                   append (cl-loop for dh in (if grey '(0) '(0 -7 7 -14 14))
                                   append (cl-loop for share in (if grey '(1.0) '(1.0 0.8 1.2 0.6))
                                                   ;; HOME itself: made again it can be a step off.
                                                   for shade = (unless (and (= dl 0) (= dh 0) (= share 1.0))
                                                                 (agent-workspace--shades-of
                                                                  (+ l dl) (* share c) (+ h dh)))
                                                   when shade
                                                   collect (cons (agent-workspace--shades-distance shade home) shade)))
                   into shades
                   finally return (cons start shades))
          (lambda (a b) (< (car a) (car b))))))

(defun agent-workspace--shades-place (home background taken &optional grey)
  "The shade nearest HOME readable on BACKGROUND and apart from those TAKEN.
None is: the readable one farthest from them; none readable, HOME.  GREY:
as for `agent-workspace--shades-near'."
  (let ((shades (seq-filter (lambda (shade) (agent-workspace--shades-readable-p shade background))
                            (mapcar #'cdr (agent-workspace--shades-near home grey))))
        (near (lambda (shade)
                (cl-loop for other in taken minimize (agent-workspace--shades-distance shade other)))))
    (or (seq-find (lambda (shade)
                    (seq-every-p (lambda (other)
                                   (>= (agent-workspace--shades-distance shade other) agent-workspace--shades-apart))
                                 taken))
                  shades)
        (car (seq-reduce (lambda (best shade)
                           (let ((apart (funcall near shade)))
                             (if (or (null best) (> apart (cdr best))) (cons shade apart) best)))
                         shades nil))
        home)))

(defun agent-workspace--shades-work-out (from)
  "The shades for FROM (`agent-workspace--shades-from'): (NAME . HEX)..."
  (let* (;; It makes some 6 MB of garbage: collected as often as Emacs does by
         ;; default, that takes ten times as long as the work.
         (gc-cons-threshold (max gc-cons-threshold (* 32 1024 1024)))
         (background (agent-workspace--shades-colour (plist-get from :background)))
         (taken (mapcar #'agent-workspace--shades-colour
                        (append (plist-get from :theme) (plist-get from :set)))))
    (cl-loop for (name . fixed) in (plist-get from :fixed)
             for grey = (equal name "coordinator")
             for home = (agent-workspace--shades-colour fixed)
             for own = (agent-workspace--shades-colour (alist-get name (plist-get from :own) nil nil #'equal))
             for shade = (agent-workspace--shades-place
                          (if (and own (agent-workspace--shades-named-p own home)) own home)
                          background
                          ;; The grey, from shadow too: an agent not there to
                          ;; work is drawn in it.
                          (if-let* ((grey) (shadow (agent-workspace--shades-colour (plist-get from :shadow))))
                              (cons shadow taken)
                            taken)
                          grey)
             do (push shade taken)
             collect (cons name (car shade)))))

(defun agent-workspace--shades-named-p (own fixed)
  "Non-nil if OWN, a theme's colour, is what the FIXED one of its name is.
A theme's isn't always: doom-gruvbox's teal is a green, doom-nord's violet
a blue, doom-plain's all greys."
  (and (>= (nth 1 (agent-workspace--shades-lch own)) 15)
       (<= (agent-workspace--shades-hue-distance own fixed) 20)))

;; ====== WHAT THEY'RE WORKED OUT FROM ======

(defun agent-workspace--shades-face (name)
  "The face of the colour of our own NAME (\"orange\", \"coordinator\")."
  (if (equal name "coordinator") 'agent-workspace-coordinator (agent-workspace-colour-face name)))

(defun agent-workspace--shades-set-p (face)
  "Non-nil if a theme or the user set FACE: it's left as it is.
With Custom or a theme, `face-spec-set' or `set-face-attribute'."
  (or (get face 'theme-face) (get face 'face-override-spec) (get face 'face-modified)))

(defun agent-workspace--shades-frame ()
  "A frame that shows more than 256 colours, the selected one first, or nil."
  (seq-find (lambda (frame) (> (display-color-cells frame) 256)) (cons (selected-frame) (frame-list))))

(defun agent-workspace--shades-theme-own (background)
  "The theme's own orange, violet and teal, (NAME . HEX) each: a Doom theme's.
BACKGROUND, the default face's, tells that it's in use: under another
theme, `doom-color' has the last Doom theme's still."
  (when-let* (((fboundp 'doom-color))
              (doom (agent-workspace--shades-colour (doom-color 'bg)))
              ((equal (car doom) background)))
    (cl-loop for name in '("orange" "violet" "teal")
             for colour = (agent-workspace--shades-colour (doom-color (intern name)))
             when colour collect (cons name (car colour)))))

(defun agent-workspace--shades-from ()
  "All that the shades are worked out from, a plist, or nil: none to work out.
`:background', `:theme' (its 8 ANSI colours), `:shadow', `:own' (its own
orange, violet and teal), `:set' (those of ours that a theme or the user
set) and `:fixed' (the others as fixed, in their order), in hex.  nil with
256 colours or fewer, or no background known."
  (when-let* ((frame (agent-workspace--shades-frame))
              (background (agent-workspace--shades-colour (face-background 'default frame t) frame)))
    (let ((hex (lambda (face) (car (agent-workspace--shades-colour (face-foreground face frame t) frame))))
          (dark (agent-workspace--shades-dark-p background))
          (set-p (lambda (entry) (agent-workspace--shades-set-p (agent-workspace--shades-face (car entry))))))
      (list :background (car background)
            :theme (delq nil (mapcar (lambda (name) (funcall hex (intern (concat "ansi-color-" name))))
                                     '("black" "red" "green" "yellow" "blue" "magenta" "cyan" "white")))
            :shadow (funcall hex 'shadow)
            :own (agent-workspace--shades-theme-own (car background))
            :set (delq nil (mapcar (lambda (entry) (funcall hex (agent-workspace--shades-face (car entry))))
                                   (seq-filter set-p agent-workspace--fixed-colours)))
            :fixed (mapcar (pcase-lambda (`(,name ,light ,dark-one)) (cons name (if dark dark-one light)))
                           (seq-remove set-p agent-workspace--fixed-colours))))))

;; ====== KEPT IN A FILE ======

(defun agent-workspace--shades-file ()
  "The file the shades worked out are kept in: ((KEY (NAME . HEX)...)...)."
  (locate-user-emacs-file "agent-workspace/shades.eld"))

(defun agent-workspace--shades-key (from)
  "FROM, and the way they're worked out, as a short string."
  (let ((print-length nil) (print-level nil))
    (secure-hash 'sha1 (prin1-to-string (list agent-workspace--shades-method from)))))

(defun agent-workspace--shades-read ()
  "What the file has, or nil: missing, or not as it's written."
  (let ((kept (condition-case nil
                  (with-temp-buffer
                    (insert-file-contents (agent-workspace--shades-file))
                    (read (current-buffer)))
                ((file-error end-of-file invalid-read-syntax) nil))))
    (when (proper-list-p kept)
      (seq-filter (lambda (entry) (and (consp entry) (stringp (car entry)))) kept))))

(defun agent-workspace--shades-saved (from)
  "The shades the file has for FROM, or nil: none, or not one for each."
  (when-let* ((shades (cdr (assoc (agent-workspace--shades-key from) (agent-workspace--shades-read))))
              ((proper-list-p shades))
              ((seq-every-p #'consp shades))
              ((equal (mapcar #'car shades) (mapcar #'car (plist-get from :fixed))))
              ((seq-every-p (lambda (shade)
                              (and (stringp (cdr shade))
                                   (string-match-p "\\`#[[:xdigit:]]\\{6\\}\\'" (cdr shade))))
                            shades)))
    shades))

(defun agent-workspace--shades-save (from shades)
  "SHADES, worked out from FROM, kept in the file, first."
  (let* ((file (agent-workspace--shades-file))
         (key (agent-workspace--shades-key from))
         (kept (cons (cons key shades) (assoc-delete-all key (agent-workspace--shades-read))))
         (print-length nil)
         (print-level nil))
    (condition-case err
        (progn
          (make-directory (file-name-directory file) t)
          ;; Renamed in place: another Emacs never reads half of it.
          (let ((part (make-temp-file (concat file "."))))
            (with-temp-file part
              (insert ";; The agents' colours in shades for each theme, worked out"
                      " (agent-workspace-shades.el).\n(")
              (dolist (entry (seq-take kept agent-workspace--shades-kept))
                (insert (prin1-to-string entry) "\n "))
              (insert ")\n"))
            (rename-file part file t)))
      (file-error (message "The agents' colours for this theme aren't saved: %s" (error-message-string err))))))

;; ====== IN USE ======

(defun agent-workspace--shades-use (shades)
  "Each face of our own in its shade of SHADES, as fixed without one.
Those a theme or the user set as they are.  Non-nil if any changed."
  (let ((changed nil))
    (pcase-dolist (`(,name . ,_) agent-workspace--fixed-colours)
      (let* ((face (agent-workspace--shades-face name))
             (shade (cdr (assoc name shades)))
             (fixed (agent-workspace--fixed-spec name))
             (spec (if shade `((((min-colors 257)) :foreground ,shade) ,@fixed) fixed)))
        (unless (or (agent-workspace--shades-set-p face) (equal (face-default-spec face) spec))
          (setq changed t)
          (face-spec-set face spec 'face-defface-spec))))
    changed))

(defun agent-workspace--shades-update ()
  "The shades for the theme in use: the file's, else worked out and saved.
Non-nil if any changed."
  (when-let* ((from (agent-workspace--shades-from)))
    (agent-workspace--shades-use
     (or (agent-workspace--shades-saved from)
         (let ((shades (agent-workspace--shades-work-out from)))
           (agent-workspace--shades-save from shades)
           shades)))))

(defun agent-workspace--shades-idle (&optional draw)
  "The shades worked out, Emacs idle, and the open apps drawn again in them.
Given up as soon as you type, for the next time it's idle.  DRAW: the apps
drawn again even if no shade changes, a run given up before this one having
changed them, perhaps."
  (setq agent-workspace--shades-timer nil)
  (pcase (while-no-input (list (agent-workspace--shades-update)))
    (`(,changed) (when (or changed draw) (agent-workspace--theme-draw-all)))
    (_ (agent-workspace--shades-soon t))))

(defun agent-workspace--shades-soon (&optional draw)
  "The shades to be worked out once Emacs is idle for a second.
DRAW: as for `agent-workspace--shades-idle'."
  (unless (memq agent-workspace--shades-timer timer-idle-list)
    (setq agent-workspace--shades-timer (run-with-idle-timer 1 nil #'agent-workspace--shades-idle draw))))

(defun agent-workspace--shades-start ()
  "The shades the file has for the theme in use; else worked out later.
As the package's parts load, and with a daemon's new frame (in
`server-after-make-frame-hook'), its first one with colours."
  (when-let* ((from (agent-workspace--shades-from)))
    (if-let* ((shades (agent-workspace--shades-saved from)))
        (agent-workspace--shades-use shades)
      (agent-workspace--shades-soon))))

(defun agent-workspace--shades-stop ()
  "The colours as fixed again: nothing follows the theme any more."
  (when (timerp agent-workspace--shades-timer)
    (cancel-timer agent-workspace--shades-timer)
    (setq agent-workspace--shades-timer nil))
  (agent-workspace--shades-use nil))

(provide 'agent-workspace-shades)

;;; agent-workspace-shades.el ends here
