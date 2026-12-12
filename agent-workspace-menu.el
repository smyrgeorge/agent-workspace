;;; agent-workspace-menu.el --- ?: the keys of where you are, as a menu  -*- lexical-binding: t; -*-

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

;; ? opens a menu of the keys of the view it's pressed in, transient's, as
;; magit's: in columns, grouped as app.el's THE KEYS groups them (here: the
;; view's own; the agent; hands; the app), each key as the view binds it, so
;; the menu never falls out of step with the keys.  A key in it runs its
;; command in that view, on the issue or agent at point; q, ? and C-g close
;; it.  It opens across the bottom of the frame, its full width, the groups
;; side by side, whatever `transient-display-buffer-action' says for other
;; menus (below the selected window: in the issue list, 50 columns).

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'transient)
(require 'agent-workspace-app)

(defconst agent-workspace--menu-display
  '(display-buffer-in-side-window
    (side . bottom) (dedicated . t) (inhibit-same-window . t)
    (window-parameters (no-other-window . t)))
  "Where ?'s menu opens: a side window at the bottom of the frame.
The frame's full width while `window-sides-vertical' is nil (its
default): under the issue list too.")

(defclass agent-workspace--menu-row (transient-suffix)
  ((keys :initarg :keys :initform nil
         :documentation "The row's keys, as typed: (\"j\" \"k\").")
   (width :initarg :width :initform 0
          :documentation "Its group's widest keys' width: its own padded to it."))
  "A row of ?'s menu: its keys joined (j/k), the first one's command its own.")

(cl-defmethod transient-format-key ((row agent-workspace--menu-row))
  "ROW's keys, each as transient shows a key, joined: j/k, RET/l/o.
Padded to its group's widest, the labels lined up."
  (let ((keys (mapconcat (lambda (key) (cl-call-next-method (clone row :key key)))
                         (oref row keys)
                         "/")))
    (concat keys (make-string (max 0 (- (oref row width) (string-width keys))) ?\s))))

(defun agent-workspace--menu-groups ()
  "The groups ?'s menu shows here (`agent-workspace--help-groups').
The view's own keys, the current buffer's, but q's row: q closes the
menu, its row saying what q does once it's closed:
  ((\"The app\" ... (((\"q\" . QUIT)) \"close; then q: leave\")))
QUIT being `transient-quit-one'."
  (mapcar (pcase-lambda (`(,title . ,rows))
            (cons title
                  (mapcar (pcase-lambda (`(,keys ,label))
                            (if (assoc "q" keys)
                                (list '(("q" . transient-quit-one)) (format "close; then q: %s" label))
                              (list keys label)))
                          rows)))
          (agent-workspace--help-groups (agent-workspace--help-map))))

(defun agent-workspace--menu-columns (_)
  "?'s menu's columns: a group each, its rows' keys as wide as its widest."
  (transient-parse-suffixes
   'agent-workspace-help
   (mapcar (pcase-lambda (`(,title . ,rows))
             (let ((width (seq-max (mapcar (pcase-lambda (`(,keys ,_))
                                             (string-width (mapconcat #'car keys "/")))
                                           rows))))
               (apply #'vector title
                      (mapcar (pcase-lambda (`(,keys ,label))
                                (list (caar keys) label (cdar keys)
                                      :class 'agent-workspace--menu-row
                                      :keys (mapcar #'car keys) :width width))
                              rows))))
           (agent-workspace--menu-groups))))

(defun agent-workspace--menu-more (_)
  "?'s menu's keys not shown on a row of their own.
A row's keys after its first (k of j/k, l and o of RET/l/o), and q and ?,
which close it."
  (transient-parse-suffixes
   'agent-workspace-help
   (append (mapcan (pcase-lambda (`(,_ . ,rows))
                     (mapcan (pcase-lambda (`(,keys ,label))
                               (mapcar (pcase-lambda (`(,key . ,command)) (list key label command))
                                       (cdr keys)))
                             rows))
                   (agent-workspace--menu-groups))
           (list (list "q" "close" #'transient-quit-one)
                 (list "?" "close" #'transient-quit-one)))))

(transient-define-prefix agent-workspace-help ()
  "?: the keys of the view it's pressed in, as a menu.
Grouped (see THE KEYS in app.el), across the bottom of the frame: a key
runs its command in the view, on the issue or agent at point; q, ? or
\\[keyboard-quit] closes it."
  [:class transient-columns :setup-children agent-workspace--menu-columns]
  [:class transient-column :hide always :setup-children agent-workspace--menu-more]
  (interactive)
  ;; Its own place, other menus where the user's setting puts them: the
  ;; prefix's display action since transient 0.8; before, the setting
  ;; itself, while it opens.
  (let ((transient-display-buffer-action agent-workspace--menu-display))
    (apply #'transient-setup 'agent-workspace-help nil nil
           (and (slot-exists-p 'transient-prefix 'display-action)
                (list :display-action agent-workspace--menu-display)))))

(provide 'agent-workspace-menu)

;;; agent-workspace-menu.el ends here
