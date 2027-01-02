;;; agent-workspace-shades-tests.el --- Tests for Agent workspace: the agents' colours in a theme's shades  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-shades.el: the 13 colours of our own and the coordinator's
;; grey in the shades of ten themes (their colours, written down here: no
;; theme's package loaded), told apart and readable; what wins over them; the
;; file they're kept in; a theme's change, and the package's start.

;;; Code:

(require 'agent-workspace-test-helper)

(defconst agent-workspace-test-shades--themes
  '((doom-one "#282c34"
     ("#282c34" "#ff6c6b" "#98be65" "#ecbe7b" "#51afef" "#c678dd" "#46d9ff" "#bbc2cf")
     "#5b6268" (("orange" . "#da8548") ("violet" . "#a9a1e1") ("teal" . "#4db5bd")))
    (doom-one-light "#fafafa"
     ("#fafafa" "#e45649" "#50a14f" "#986801" "#4078f2" "#a626a4" "#0184bc" "#383a42")
     "#9ca0a4" (("orange" . "#da8548") ("violet" . "#b751b6") ("teal" . "#4db5bd")))
    (doom-gruvbox "#282828"
     ("#282828" "#fb4934" "#b8bb26" "#fabd2f" "#83a598" "#b16286" "#8ec07c" "#ebdbb2")
     "#7c6f64" (("orange" . "#fe8019") ("violet" . "#d3869b") ("teal" . "#8ec07c")))
    (doom-nord "#2e3440"
     ("#2e3440" "#bf616a" "#a3be8c" "#ebcb8b" "#81a1c1" "#b48ead" "#88c0d0" "#eceff4")
     "#4c566a" (("orange" . "#d08770") ("violet" . "#5d80ae") ("teal" . "#8fbcbb")))
    (doom-dracula "#282a36"
     ("#282a36" "#ff5555" "#50fa7b" "#f1fa8c" "#61bfff" "#ff79c6" "#8be9fd" "#f8f8f2")
     "#6272a4" (("orange" . "#ffb86c") ("violet" . "#bd93f9") ("teal" . "#0189cc")))
    (doom-tokyo-night "#1a1b26"
     ("#1a1b26" "#f7768e" "#73daca" "#e0af68" "#7aa2f7" "#bb9af7" "#b4f9f8" "#a9b1d6")
     "#9099c0" (("orange" . "#ff9e64") ("violet" . "#9aa5ce") ("teal" . "#2ac3de")))
    (doom-solarized-light "#fdf6e3"
     ("#fdf6e3" "#dc322f" "#859900" "#b58900" "#268bd2" "#d33682" "#2aa198" "#556b72")
     "#d6d6d6" (("orange" . "#cb4b16") ("violet" . "#6c71c4") ("teal" . "#35a69c")))
    (doom-gruvbox-light "#fbf1c7"
     ("#fbf1c7" "#9d0006" "#79740e" "#b57614" "#076678" "#b16286" "#427b58" "#282828")
     "#504945" (("orange" . "#af3a03") ("violet" . "#8f3f71") ("teal" . "#4db5bd")))
    (modus-vivendi "#000000"
     ("#000000" "#ff5f59" "#44bc44" "#d0bc00" "#2fafff" "#feacd0" "#00d3d0" "#a6a6a6")
     "#989898" nil)
    (modus-operandi "#ffffff"
     ("#000000" "#a60000" "#006800" "#6f5500" "#0031a9" "#721045" "#005e8b" "#a6a6a6")
     "#595959" nil))
  "The themes: (NAME BACKGROUND THE-8 SHADOW OWN).
Their default background, their ANSI colours from black to white, their
shadow, and a Doom theme's own orange, violet and teal.")

(defun agent-workspace-test-shades--from (theme)
  "What THEME's shades are worked out from, as `agent-workspace--shades-from'."
  (pcase-let* ((`(,background ,ansi ,shadow ,own) (cdr (assq theme agent-workspace-test-shades--themes)))
               (dark (agent-workspace--shades-dark-p (agent-workspace--shades-colour background))))
    (list :background background :theme ansi :shadow shadow :own own :set nil
          :fixed (mapcar (pcase-lambda (`(,name ,light ,dark-one)) (cons name (if dark dark-one light)))
                         agent-workspace--fixed-colours))))

(defun agent-workspace-test-shades--distance (a b)
  "How far apart the hex colours A and B look."
  (agent-workspace--shades-distance (agent-workspace--shades-colour a) (agent-workspace--shades-colour b)))

(defun agent-workspace-test-shades--contrast (a b)
  "The contrast of the hex colours A and B."
  (let ((lights (mapcar (lambda (colour) (+ 0.05 (nth 2 (agent-workspace--shades-colour colour)))) (list a b))))
    (/ (apply #'max lights) (apply #'min lights))))

(defun agent-workspace-test-shades--put-back (faces)
  "Each of FACES as its package defines it, nothing of a test's left."
  (dolist (face faces)
    (dolist (property '(theme-face face-override-spec customized-face saved-face))
      (put face property nil)))
  (agent-workspace--shades-use nil)
  (dolist (face faces)
    (face-spec-set face (face-default-spec face) 'face-defface-spec)))

(defmacro agent-workspace-test-shades (colours &rest body)
  "BODY on a display of COLOURS colours, in modus-vivendi's.
The shades' file in a folder of the test's own, no Doom theme, no timer
left, and the faces put back after."
  (declare (indent 1))
  `(let* ((user-emacs-directory (file-name-as-directory (make-temp-file "shades" t)))
          (agent-workspace--shades-timer nil)
          (colours ,colours)
          (ours (mapcar (lambda (entry) (agent-workspace--shades-face (car entry))) agent-workspace--fixed-colours))
          (theirs (append '(default shadow)
                          (mapcar (lambda (name) (intern (concat "ansi-color-" name)))
                                  '("black" "red" "green" "yellow" "blue" "magenta" "cyan" "white"))))
          (before (mapcar (lambda (face)
                            (list face :foreground (face-attribute face :foreground)
                                  :background (face-attribute face :background)))
                          theirs)))
     (cl-letf (((symbol-function 'display-color-cells) (lambda (&rest _) colours))
               ((symbol-function 'doom-color) nil))
       (unwind-protect
           (progn
             (agent-workspace-test-shades--put-back ours)
             (agent-workspace-test-shades--wear 'modus-vivendi)
             ,@body)
         (when (timerp agent-workspace--shades-timer) (cancel-timer agent-workspace--shades-timer))
         (pcase-dolist (`(,face . ,attributes) before)
           (apply #'set-face-attribute face nil attributes))
         (setq colours 0)
         (agent-workspace-test-shades--put-back ours)))))

(defun agent-workspace-test-shades--wear (theme)
  "The default face, shadow and the 8 ANSI faces in THEME's colours."
  (pcase-let ((`(,background ,ansi ,shadow) (cdr (assq theme agent-workspace-test-shades--themes))))
    (set-face-attribute 'default nil :background background)
    (set-face-attribute 'shadow nil :foreground shadow)
    (cl-mapc (lambda (name colour)
               (set-face-attribute (intern (concat "ansi-color-" name)) nil :foreground colour))
             '("black" "red" "green" "yellow" "blue" "magenta" "cyan" "white") ansi)))

(defun agent-workspace-test-shades--shown (name)
  "The colour of our own NAME, as its face shows it."
  (face-foreground (agent-workspace--shades-face name) nil t))

(defmacro agent-workspace-test-shades--counting (&rest body)
  "How many times the shades are worked out in BODY."
  (declare (indent 0))
  `(let ((count 0) (work-out (symbol-function 'agent-workspace--shades-work-out)))
     (cl-letf (((symbol-function 'agent-workspace--shades-work-out)
                (lambda (from) (cl-incf count) (funcall work-out from))))
       ,@body)
     count))

;; ====== WORKED OUT ======

(ert-deftest agent-workspace-shades/told-apart-and-readable ()
  "In ten themes, each of the 13 and the grey is at least 10 from each other
and from the theme's 8, and readable on its background: 3 on a dark one, 4.5
on a light one.  Each keeps its name, and a hue near its name's; the grey
none to speak of."
  (dolist (theme (mapcar #'car agent-workspace-test-shades--themes))
    (let* ((from (agent-workspace-test-shades--from theme))
           (shades (agent-workspace--shades-work-out from))
           (background (plist-get from :background))
           (least (if (agent-workspace--shades-dark-p (agent-workspace--shades-colour background)) 3 4.5)))
      (should (equal (mapcar #'car shades) (mapcar #'car agent-workspace--fixed-colours)))
      (cl-loop for ((name . shade) . others) on shades
               for lch = (agent-workspace--shades-lch (agent-workspace--shades-colour shade))
               for fixed = (cdr (assoc name (plist-get from :fixed)))
               do (ert-info ((format "%s: %s, %s" theme name shade))
                    (should (>= (agent-workspace-test-shades--contrast shade background) least))
                    (dolist (other (append (plist-get from :theme) (mapcar #'cdr others)))
                      (ert-info (other)
                        (should (>= (agent-workspace-test-shades--distance shade other) 10))))
                    (if (equal name "coordinator")
                        (should (< (nth 1 lch) 8))
                      (should (<= (agent-workspace--shades-hue-distance (agent-workspace--shades-colour shade)
                                                                        (agent-workspace--shades-colour fixed))
                                  20))))))))

(ert-deftest agent-workspace-shades/none-far-enough ()
  "No shade far enough from those taken: the farthest that can be read.
None that can be read: the colour as it is."
  (let* ((colour #'agent-workspace--shades-colour)
         (home (funcall colour "#fe933b"))
         (taken (list (funcall colour "#fe933b") (funcall colour "#c25602"))))
    (let* ((agent-workspace--shades-apart 200)
           (shade (agent-workspace--shades-place home (funcall colour "#000000") taken)))
      (should (> (agent-workspace--shades-distance shade (car taken)) 10))
      (should (> (agent-workspace--shades-distance shade (cadr taken)) 10)))
    (should (equal (agent-workspace--shades-place home (funcall colour "#777777") taken) home))))

(ert-deftest agent-workspace-shades/a-theme-s-own-orange ()
  "A Doom theme's own orange, violet and teal are started from while it's in
use, each only when it's what its name says: doom-gruvbox's teal is a green."
  (let* ((from (agent-workspace-test-shades--from 'doom-gruvbox))
         (shades (agent-workspace--shades-work-out from)))
    (should (equal (cdr (assoc "orange" shades)) "#fe8019"))
    (should (equal (cdr (assoc "teal" shades))
                   (cdr (assoc "teal" (agent-workspace--shades-work-out (plist-put from :own nil)))))))
  (agent-workspace-test-shades 16777216
    ;; No Doom.
    (should-not (plist-get (agent-workspace--shades-from) :own))
    (cl-letf* ((doom '((bg . "#282c34") (orange . "#da8548") (violet . "#a9a1e1") (teal . nil)))
               ((symbol-function 'doom-color) (lambda (name &rest _) (alist-get name doom))))
      ;; Another theme after doom-one: `doom-color' has doom-one's still.
      (should-not (plist-get (agent-workspace--shades-from) :own))
      (agent-workspace-test-shades--wear 'doom-one)
      (should (equal (plist-get (agent-workspace--shades-from) :own)
                     '(("orange" . "#da8548") ("violet" . "#a9a1e1")))))))

;; ====== IN USE ======

(ert-deftest agent-workspace-shades/a-theme-s-change ()
  "A theme's change gives each face its shade; the ones left over keep theirs."
  (agent-workspace-test-shades 16777216
    ;; As fixed, the theme's magenta.
    (should (< (agent-workspace-test-shades--distance (agent-workspace-test-shades--shown "pink") "#feacd0") 1))
    (should (agent-workspace--shades-update))
    (let ((pink (agent-workspace-test-shades--shown "pink")))
      (should (>= (agent-workspace-test-shades--distance pink "#feacd0") 10))
      (should-not (agent-workspace--shades-update))
      (agent-workspace-test-shades--wear 'modus-operandi)
      (should (agent-workspace--shades-update))
      (should-not (equal (agent-workspace-test-shades--shown "pink") pink))
      (should (>= (agent-workspace-test-shades--distance (agent-workspace-test-shades--shown "sky") "#005e8b") 10)))
    (agent-workspace--shades-stop)
    (should (equal (face-default-spec 'agent-workspace-colour-pink) (agent-workspace--fixed-spec "pink")))))

(ert-deftest agent-workspace-shades/256-colours ()
  "With 256 colours or fewer they stay as fixed: on a terminal beside a
graphical frame too."
  (agent-workspace-test-shades 256
    (should-not (agent-workspace--shades-from))
    (should-not (agent-workspace--shades-update))
    (setq colours 16777216)
    (should (agent-workspace--shades-update))
    (should-not (equal (agent-workspace-test-shades--shown "pink") "#ffaed4"))
    (setq colours 256)
    (face-spec-recalc 'agent-workspace-colour-pink (selected-frame))
    (should (member (agent-workspace-test-shades--shown "pink") '("#ffaed4" "#d04a9c")))))

(ert-deftest agent-workspace-shades/a-face-set-keeps-its-colour ()
  "A face a theme set, or the user, with Custom or `set-face-attribute', keeps
that colour, and the others keep away from it; once the theme goes, its
shade again."
  (agent-workspace-test-shades 16777216
    (custom-declare-theme 'agent-workspace-test-shades nil)
    (custom-theme-set-faces 'agent-workspace-test-shades '(agent-workspace-colour-orange ((t :foreground "#ffaed4"))))
    (unwind-protect
        (progn
          (enable-theme 'agent-workspace-test-shades)
          (set-face-attribute 'agent-workspace-colour-teal nil :foreground "#112233")
          (custom-set-faces '(agent-workspace-colour-lime ((t :foreground "#445566"))))
          (should (agent-workspace--shades-update))
          (should (equal (mapcar #'agent-workspace-test-shades--shown '("orange" "teal" "lime"))
                         '("#ffaed4" "#112233" "#445566")))
          (should (>= (agent-workspace-test-shades--distance (agent-workspace-test-shades--shown "pink") "#ffaed4") 10)))
      (disable-theme 'agent-workspace-test-shades))
    (should (agent-workspace--shades-update))
    (should-not (equal (agent-workspace-test-shades--shown "orange") "#ffaed4"))
    (should (equal (mapcar #'agent-workspace-test-shades--shown '("teal" "lime")) '("#112233" "#445566")))))

;; ====== KEPT ======

(ert-deftest agent-workspace-shades/worked-out-once ()
  "A theme's shades are worked out once: a later session reads them.  Again
when what they're worked out from changes, or the way they are."
  (agent-workspace-test-shades 16777216
    (should (= (agent-workspace-test-shades--counting (agent-workspace--shades-update)) 1))
    (let ((pink (agent-workspace-test-shades--shown "pink")))
      ;; Another session: the faces as the package defines them.
      (agent-workspace--shades-use nil)
      (should (= (agent-workspace-test-shades--counting (agent-workspace--shades-start)) 0))
      (should-not agent-workspace--shades-timer)
      (should (equal (agent-workspace-test-shades--shown "pink") pink)))
    ;; Another theme, then back.
    (agent-workspace-test-shades--wear 'doom-nord)
    (should (= (agent-workspace-test-shades--counting (agent-workspace--shades-update)) 1))
    (agent-workspace-test-shades--wear 'modus-vivendi)
    (should (= (agent-workspace-test-shades--counting (agent-workspace--shades-update)) 0))
    (set-face-attribute 'ansi-color-red nil :foreground "#ff0000")
    (should (= (agent-workspace-test-shades--counting (agent-workspace--shades-update)) 1))
    (let ((agent-workspace--shades-method (1+ agent-workspace--shades-method)))
      (should (= (agent-workspace-test-shades--counting (agent-workspace--shades-update)) 1)))
    (let ((agent-workspace--shades-kept 2))
      (set-face-attribute 'ansi-color-red nil :foreground "#ee0000")
      (agent-workspace--shades-update)
      (should (= (length (agent-workspace--shades-read)) 2)))
    (should (equal (directory-files (file-name-directory (agent-workspace--shades-file)) nil "\\`[^.]")
                   '("shades.eld")))))

(ert-deftest agent-workspace-shades/a-file-that-can-t-be-used ()
  "A file that's empty, cut, not ours, or whose shades aren't colours: they're
worked out again, with no error, and saved.  One that can't be written says
so, the shades in use all the same."
  (agent-workspace-test-shades 16777216
    (let* ((file (agent-workspace--shades-file))
           (key (agent-workspace--shades-key (agent-workspace--shades-from)))
           (names (mapcar #'car agent-workspace--fixed-colours)))
      (make-directory (file-name-directory file) t)
      (dolist (text (list "" "((\"ab" ")" "#<buffer x>" "12" "(1 . 2)" "(1 (2))"
                          (format "((%S))" key)
                          (format "((%S . 3))" key)
                          (format "((%S 1 2))" key)
                          (format "((%S (\"pink\" . \"#ffaed4\")))" key)
                          (format "(%S)" (cons key (mapcar (lambda (name) (cons name "pinkish")) names)))))
        (ert-info (text)
          (with-temp-file file (insert text))
          (should (= (agent-workspace-test-shades--counting (agent-workspace--shades-update)) 1))
          (should (= (agent-workspace-test-shades--counting (agent-workspace--shades-update)) 0))))
      (agent-workspace--shades-use nil)
      (delete-directory (file-name-directory file) t)
      (with-temp-file (directory-file-name (file-name-directory file)) (insert "a file there"))
      (should (agent-workspace--shades-update))
      (should-not (equal (agent-workspace-test-shades--shown "pink") "#ffaed4")))))

(ert-deftest agent-workspace-shades/at-the-start ()
  "With no shades saved, the package starts with the fixed colours, works them
out once Emacs is idle, then draws the apps again; given up as you type, it
starts over when Emacs is next idle."
  (agent-workspace-test-shades 16777216
    (let ((drawn 0))
      (cl-letf (((symbol-function 'agent-workspace--theme-draw-all) (lambda () (cl-incf drawn))))
        (should (= (agent-workspace-test-shades--counting (agent-workspace--shades-start)) 0))
        (should (equal (agent-workspace-test-shades--shown "pink") "#ffaed4"))
        (should (memq agent-workspace--shades-timer timer-idle-list))
        (cancel-timer agent-workspace--shades-timer)
        ;; A key typed: `while-no-input' gives t.
        (cl-letf (((symbol-function 'agent-workspace--shades-update) (lambda () (throw throw-on-input t))))
          (agent-workspace--shades-idle))
        (should (= drawn 0))
        (should (memq agent-workspace--shades-timer timer-idle-list))
        (cancel-timer agent-workspace--shades-timer)
        (agent-workspace--shades-idle)
        (should (= drawn 1))
        (should-not agent-workspace--shades-timer)
        (should-not (equal (agent-workspace-test-shades--shown "pink") "#ffaed4"))))))

(ert-deftest agent-workspace-shades/a-key-typed-as-the-last-face-is-set ()
  "A run given up once it set the faces: the next one, which finds none to
change, draws the apps again all the same."
  (agent-workspace-test-shades 16777216
    (let ((drawn 0) (update (symbol-function 'agent-workspace--shades-update)))
      (cl-letf (((symbol-function 'agent-workspace--theme-draw-all) (lambda () (cl-incf drawn))))
        (agent-workspace--shades-start)
        (cancel-timer agent-workspace--shades-timer)
        (cl-letf (((symbol-function 'agent-workspace--shades-update)
                   (lambda () (funcall update) (throw throw-on-input t))))
          (agent-workspace--shades-idle))
        (should-not (equal (agent-workspace-test-shades--shown "pink") "#ffaed4"))
        (should (= drawn 0))
        (let ((timer agent-workspace--shades-timer))
          (cancel-timer timer)
          (apply (timer--function timer) (timer--args timer)))
        (should (= drawn 1))
        (should-not agent-workspace--shades-timer)))))

(provide 'agent-workspace-shades-tests)

;;; agent-workspace-shades-tests.el ends here
