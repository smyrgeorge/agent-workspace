;;; agent-workspace-hands.el --- Raised hands answered from one place  -*- lexical-binding: t; -*-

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

;; Raised hands answered from one place.
;;
;; A raised hand's options:
;; - a permission: agent-shell's own buttons in the agent's session (Allow,
;;   Always allow, Reject...), pressed as they are, from anywhere;
;; - a question on its Agent UI canvas, a choice: its options, answered as
;;   the canvas's own Answer button does (the answer sent to the agent, the
;;   question answered there);
;; - a question in its session (agent-shell's form, an elicitation: Claude
;;   Code's AskUserQuestion's), one single select: its options, answered as
;;   the form's own Submit does (the option picked, submitted);
;; - anything else (several questions, another kind of field, another kind
;;   of question): "go to it", its pane opened, the cursor on it.
;; They're buttons in the room's feed (under the hand; "→ Allow (you)" once
;; answered there; gone when it's answered elsewhere), on the agent's bar and
;; its pane's header line; A picks one; a goes to the next raised hand.
;;
;; A question in its session with a free answer (its "Other": one question
;; and its free-text companion, or a text field alone) is answered with your
;; own words too: `agent-workspace-hand-answer-text', or typed at A's prompt.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-ui-canvas-name "agent-ui-agent")
(declare-function agent-ui-permission-buttons "agent-ui-agent")
(declare-function agent-ui-press-permission "agent-ui-agent")
(declare-function agent-workspace--app "agent-workspace-app")
(declare-function agent-workspace--current "agent-workspace-app")
(declare-function agent-workspace--room-buffer "agent-workspace-room")
(declare-function agent-workspace--room-redraw-soon "agent-workspace-room")
(declare-function agent-workspace--session-shown "agent-workspace-app")
(declare-function agent-workspace-agent-tabs "agent-workspace-stage")
(declare-function agent-workspace-next-hand "agent-workspace-app")
(declare-function agent-workspace-send "agent-workspace-session")
(defvar agent-workspace--room-entries)
(defvar agent-workspace--room-indent)

(declare-function agent-ui-get "agent-ui-canvas")
(declare-function agent-ui-update "agent-ui-canvas")
(declare-function agent-ui-ask-answer-text "agent-ui-ask")
(declare-function agent-ui-ask-answered-text "agent-ui-ask")
(declare-function agent-ui-canvas-buffer-name "agent-ui-canvas")
(declare-function agent-ui-show-question "agent-ui-agent")
(declare-function agent-shell-jump-to-latest-permission-button-row "agent-shell")

;; ====== A QUESTION IN ITS SESSION ======
;; agent-shell's form (an elicitation), still waiting: core.el's
;; `agent-workspace--session-question'. Answered as its Submit does:
;; agent-shell's values set, then submitted (its required answers checked),
;; under `fboundp': an agent-shell without forms asks none.

(defun agent-workspace--session-question-fields (elicitation)
  "ELICITATION's questions: its fields, each free answer folded in.

ELICITATION's questions: its fields, a select's free answer (its free-text
companion, Claude Code's \"Other\") folded into the select, as its
:custom-key, and not a question of its own.  Folded by `agent-shell'
\(its schema marked it, or an ask-the-user tool's KEY_custom), else here,
named KEY_custom beside the select KEY (`agent-shell' before 2026-12-11).

For example, Claude Code's one question,

  (((:key . \"question_0\") (:type . single-select) (:options ...))
   ((:key . \"question_0_custom\") (:type . string) (:title . \"Other\")))

is one: ((:custom-key . \"question_0_custom\") (:key . \"question_0\")...)."
  (let* ((fields (alist-get :fields elicitation))
         (named (seq-keep (lambda (field)
                            (when-let* (((memq (alist-get :type field) '(single-select multi-select)))
                                        ((not (alist-get :custom-key field)))
                                        (key (concat (alist-get :key field) "_custom"))
                                        ((seq-find (lambda (other)
                                                     (and (eq (alist-get :type other) 'string)
                                                          (not (alist-get :folded-into other))
                                                          (equal (alist-get :key other) key)))
                                                   fields)))
                              (cons (alist-get :key field) key)))
                          fields)))
    (seq-keep (lambda (field)
                (let ((key (alist-get :key field)))
                  (cond ((alist-get :folded-into field) nil)
                        ((rassoc key named) nil)
                        ((assoc key named) (cons (cons :custom-key (cdr (assoc key named))) field))
                        (t field))))
              fields)))

(defun agent-workspace--session-field (agent)
  "AGENT's question in its session, if it asks one thing: its field.
Its field (`agent-workspace--session-question-fields'), its free answer
folded in; nil if it asks several, or asks nothing now."
  (when-let* ((question (agent-workspace--session-question agent))
              (fields (agent-workspace--session-question-fields (cadr question)))
              ((null (cdr fields))))
    (car fields)))

(defun agent-workspace--session-text-values (agent text)
  "AGENT's question in its session answered with TEXT, as its values.

AGENT's question in its session answered with TEXT, its free answer:
\((KEY . VALUE)...), agent-shell's values to set (nil VALUE: none), as
\((\"question_0_custom\" . TEXT) (\"question_0\")): the select's pick
cleared (`agent-shell' starts it on its first option), the text alone the
answer.  A text field alone: ((KEY . TEXT)).  Nil if it takes no text:
several questions, a select with no free answer, another field."
  (when-let* ((field (agent-workspace--session-field agent)))
    (cond ((alist-get :custom-key field)
           (list (cons (alist-get :custom-key field) text) (list (alist-get :key field))))
          ((eq (alist-get :type field) 'string)
           (list (cons (alist-get :key field) text))))))

(defun agent-workspace--session-answer (agent values)
  "AGENT's question in its session answered with VALUES, submitted.
VALUES: ((KEY . VALUE)...), agent-shell's (nil VALUE: none).  Set, then
submitted, as its form's Submit does: a required question left
unanswered, a user error, nothing sent."
  (pcase-let ((`(,state ,elicitation)
               (or (agent-workspace--session-question agent)
                   (user-error "%s no longer asks that: nothing answered" (agent-workspace-agent-name agent)))))
    (with-current-buffer (agent-workspace-agent-buffer agent)
      (if (and (fboundp 'agent-shell-elicitation--set-values) (fboundp 'agent-shell-elicitation--submit))
          (let ((id (alist-get :id elicitation)))
            (agent-shell-elicitation--set-values state id values)
            (agent-shell-elicitation--submit :state state :id id))
        (user-error "This agent-shell answers no form from elsewhere: go to %s's"
                    (agent-workspace-agent-name agent))))))

(defun agent-workspace--session-options (agent)
  "AGENT's question in its session, if it's one single select: its options.
\((LABEL . PRESS)...), LABEL an option's title (else its value), PRESS
answering with it (the text typed as its free answer cleared: the pick
alone the answer)."
  (when-let* ((field (agent-workspace--session-field agent))
              ((eq (alist-get :type field) 'single-select)))
    (mapcar (lambda (option)
              (cons (format "%s" (or (alist-get :title option) (alist-get :value option)))
                    (lambda ()
                      (agent-workspace--session-answer
                       agent (cons (cons (alist-get :key field) (alist-get :value option))
                                   (and (alist-get :custom-key field)
                                        (list (list (alist-get :custom-key field)))))))))
            (alist-get :options field))))

;; ====== QUESTIONS ASKED AS A PERMISSION ======
;; Qwen Code's ask_user_question: a permission request (Submit, Cancel), its
;; questions its tool call's input (core.el's
;; `agent-workspace--permission-questions'), their answers in a field of
;; the response its kind names (its :question-permission: answers, by
;; question index). agent-shell sends none: its Submit is pressed with that
;; field added to acp's response. One question is answered here: its
;; option, or your own words.

(defun agent-workspace--permission-question (agent)
  "AGENT's raised hand's one question asked as a permission, or nil.
\(QUESTION . FIELD): QUESTION its alist, FIELD the response's field its
answer goes in (its kind's :question-permission).  nil if its hand isn't
raised for one, or for several."
  (when-let* (((eq (agent-workspace-agent-state agent) 'hand))
              (questions (plist-get (agent-workspace-agent-ask agent) :questions))
              ((null (cdr questions)))
              (field (agent-workspace--kind-get (agent-workspace-agent-kind agent) :question-permission)))
    (cons (car questions) field)))

(defun agent-workspace--permission-question-answer (agent answer)
  "AGENT's question asked as a permission answered with ANSWER, a string.
Its Submit (its permission's first button, but one labelled Submit)
pressed, as in its session, with ANSWER in the response's field
\(`agent-workspace--permission-question'): {\"answers\": {\"0\": ANSWER}}.
A user error, nothing answered, if it no longer asks."
  (let* ((name (agent-workspace-agent-name agent))
         (field (cdr (or (agent-workspace--permission-question agent)
                         (user-error "%s no longer asks that: nothing answered" name))))
         (buffer (agent-workspace-agent-buffer agent))
         (buttons (and (buffer-live-p buffer) (agent-ui-permission-buttons buffer)))
         (submit (car (or (seq-find (lambda (button) (string-prefix-p "Submit" (car button))) buttons)
                          (car buttons))))
         (make (symbol-function 'acp-make-session-request-permission-response)))
    (unless submit
      (user-error "%s no longer asks that: nothing answered" name))
    (cl-letf (((symbol-function 'acp-make-session-request-permission-response)
               (lambda (&rest args)
                 (let ((response (apply make args)))
                   (setf (alist-get field (alist-get :result response))
                         (list (cons (intern "0") answer)))
                   response))))
      (agent-ui-press-permission buffer submit))))

(defun agent-workspace--permission-question-options (agent)
  "AGENT's question asked as a permission, if it picks one: its options.
\((LABEL . PRESS)...), PRESS answering with LABEL; nil for a question
with no options, or several picked (multiSelect)."
  (when-let* ((question (car (agent-workspace--permission-question agent)))
              ((not (eq (alist-get 'multiSelect question) t)))
              (options (append (alist-get 'options question) nil)))
    (mapcar (lambda (option)
              (let ((label (format "%s" (alist-get 'label option))))
                (cons label (lambda () (agent-workspace--permission-question-answer agent label)))))
            options)))

(defun agent-workspace-hand-takes-text-p (agent)
  "Non-nil if AGENT's raised hand takes your own words as its answer.
Its question in its session with a free answer, or its one question
asked as a permission."
  (or (agent-workspace--session-text-values agent "")
      (agent-workspace--permission-question agent)))

;; ====== A HAND'S OPTIONS ======

(defun agent-workspace--canvas-choice (agent)
  "AGENT's raised hand's question on its canvas, if it's a choice:
\(CANVAS ID ELEMENT), CANVAS its name."
  (let ((ask (agent-workspace-agent-ask agent)))
    (when-let* ((canvas (plist-get ask :canvas))
                ((buffer-live-p canvas))
                (id (plist-get ask :id))
                (name (agent-ui-canvas-name canvas))
                (element (condition-case nil (agent-ui-get id :canvas name) (error nil))))
      (when (equal (plist-get element :type) "choice")
        (list name id element)))))

(defun agent-workspace-hand-options (agent)
  "AGENT's raised hand's options:
\((LABEL . PRESS)...), PRESS a function of no argument answering it so;
nil if its hand isn't raised."
  (when (eq (agent-workspace-agent-state agent) 'hand)
    (let ((buffer (agent-workspace-agent-buffer agent)))
      (or
       ;; A permission: agent-shell's own buttons.
       (and (eq (plist-get (agent-workspace-agent-ask agent) :kind) 'permission)
            (buffer-live-p buffer)
            (mapcar (lambda (button)
                      (let ((label (car button)))
                        (cons label (lambda () (agent-ui-press-permission buffer label)))))
                    (agent-ui-permission-buttons buffer)))
       ;; A choice on its canvas: its options.
       (when-let* ((choice (agent-workspace--canvas-choice agent)))
         (pcase-let ((`(,canvas ,id ,element) choice))
           (mapcar (lambda (option)
                     (let ((label (if (stringp option) option (plist-get option :label))))
                       (cons label
                             (lambda ()
                               (agent-workspace-send
                                agent (agent-ui-ask-answer-text (format "choice %s" id)
                                                                (plist-get element :question)
                                                                (list label) nil)
                                :submit t)
                               (agent-ui-update id (list :answered (agent-ui-ask-answered-text (list label) nil))
                                                :canvas canvas)))))
                   (plist-get element :options))))
       ;; A question in its session, one single select: its options.
       (agent-workspace--session-options agent)
       ;; A question asked as a permission (Qwen Code's): its options.
       (agent-workspace--permission-question-options agent)
       ;; Anything else: go to it.
       (list (cons "Go to it" (lambda () (agent-workspace--go-to-hand agent))))))))

(defun agent-workspace--go-to-hand (agent)
  "AGENT selected, the cursor on what it asks:
its permission's buttons (its session shown), or its question (its
canvas's tab shown: its own, ask...)."
  (let* ((ask (agent-workspace-agent-ask agent))
         (canvas (plist-get ask :canvas))
         (canvas (and (buffer-live-p canvas) (memq canvas (agent-workspace-agent-tabs agent)) canvas)))
    (unless canvas
      (agent-workspace--session-shown agent))
    (agent-workspace-select agent t)
    (if-let* ((window (and canvas (get-buffer-window canvas))))
        (progn
          (select-window window)
          ;; Agent UI's own: the cursor on it, all of it in view.
          (when-let* ((id (plist-get ask :id)))
            (condition-case nil (agent-ui-show-question canvas id t) (error nil))))
      (when (buffer-live-p (agent-workspace-agent-buffer agent))
        (with-current-buffer (agent-workspace-agent-buffer agent)
          (if (and (eq (plist-get ask :kind) 'question) (fboundp 'agent-shell-elicitation-jump-to-latest-form))
              ;; Its form in its session: the cursor on its question.
              (agent-shell-elicitation-jump-to-latest-form)
            (condition-case nil (agent-shell-jump-to-latest-permission-button-row) (error nil))))))))

(defun agent-workspace-hand-answer (agent label &optional key)
  "Answer AGENT's raised hand with its option LABEL.

Answer AGENT's raised hand with its option LABEL (see
`agent-workspace-hand-options'): said in its room.  KEY: only if it's still
the hand KEY names (`agent-workspace--ask-key': a button drawn for it),
else a user error, nothing answered."
  (when (and key (not (and (eq (agent-workspace-agent-state agent) 'hand)
                           (equal (agent-workspace--ask-key (agent-workspace-agent-ask agent)) key))))
    (user-error "%s no longer asks that: nothing answered" (agent-workspace-agent-name agent)))
  (let ((press (cdr (assoc label (agent-workspace-hand-options agent)))))
    (unless press
      (user-error "%s's hand has no option %s" (agent-workspace-agent-name agent) label))
    (let ((ask (agent-workspace-agent-ask agent)))
      (funcall press)
      (unless (equal label "Go to it")
        (agent-workspace--room-answered agent ask label)))))

(defun agent-workspace-hand-answer-text (agent text &optional key)
  "Answer AGENT's question in its session with TEXT, its free answer.

Answer AGENT's raised hand's question in its session (agent-shell's form:
Claude Code's AskUserQuestion's) with TEXT, as its free answer (its
\"Other\"), submitted: said in its room.  It takes one: one question
with a free answer, a text field alone, or one question asked as a
permission (Qwen Code's).  A user error, nothing
answered, if it doesn't (a permission, a question on its canvas, several
questions, a select with no free answer), if TEXT is blank, or with
KEY, if it's no longer the hand KEY names (`agent-workspace--ask-key').

  (agent-workspace-hand-answer-text (agent-workspace-agent \"sam\")
                                    \"Neither: rebase it first\")"
  (let ((name (agent-workspace-agent-name agent))
        (ask (agent-workspace-agent-ask agent))
        (text (string-trim text)))
    (when (and key (not (and (eq (agent-workspace-agent-state agent) 'hand)
                             (equal (agent-workspace--ask-key ask) key))))
      (user-error "%s no longer asks that: nothing answered" name))
    (when (string-empty-p text)
      (user-error "No answer for %s: the text is empty" name))
    (if (agent-workspace--permission-question agent)
        (agent-workspace--permission-question-answer agent text)
      (agent-workspace--session-answer
       agent (or (agent-workspace--session-text-values agent text)
                 (user-error "%s asks nothing a text answers (%s): nothing answered"
                             name (if (eq (agent-workspace-agent-state agent) 'hand)
                                      (agent-workspace-state-text agent)
                                    "no hand raised")))))
    (agent-workspace--room-answered
     agent ask (if (string-search "\n" text) (concat (car (split-string text "\n")) " …") text))))

;; ====== IN THE ROOM ======

(defun agent-workspace--ask-key (ask)
  "A raised hand's ASK, as the room's entry for it remembers it:
its own key (`agent-workspace--raise-hand')."
  (or (plist-get ask :key)
      (plist-get ask :request-id)
      (and (plist-get ask :id) (format "%s/%s" (plist-get ask :id) (plist-get ask :title)))
      (plist-get ask :title)))

(defun agent-workspace--room-answered (agent ask label)
  "AGENT's hand ASK answered LABEL from here: its room's entry says so."
  (let ((project (agent-workspace-agent-project agent))
        (key (agent-workspace--ask-key ask)))
    (when-let* ((buffer (and (agent-workspace--app project) (agent-workspace--room-buffer project))))
      (with-current-buffer buffer
        (dolist (entry agent-workspace--room-entries)
          (when (and (eq (plist-get entry :kind) 'hand)
                     (equal (plist-get entry :agent) (agent-workspace-agent-name agent))
                     (equal (plist-get entry :ask) key))
            (plist-put entry :answered label))))
      (agent-workspace--room-redraw-soon project))))

(defun agent-workspace--hand-buttons (agent ask-key)
  "Buttons for AGENT's raised hand, if it's still the one ASK-KEY names:
its options, each pressing it."
  (when (and (eq (agent-workspace-agent-state agent) 'hand)
             (equal (agent-workspace--ask-key (agent-workspace-agent-ask agent)) ask-key))
    (mapconcat (lambda (option)
                 (let ((label (car option)))
                   (propertize (concat "[" label "]")
                               'agent-workspace-button t
                               'face 'agent-workspace-button
                               'mouse-face 'highlight
                               'help-echo (format "%s: %s" (agent-workspace-agent-name agent) label)
                               'local-map (let ((map (make-sparse-keymap))
                                                (press (lambda () (interactive)
                                                         (agent-workspace-hand-answer agent label ask-key))))
                                            (define-key map [header-line mouse-1] press)
                                            map)
                               'keymap (let ((map (make-sparse-keymap))
                                             (press (lambda () (interactive)
                                                      (agent-workspace-hand-answer agent label ask-key))))
                                         (define-key map [mouse-1] press)
                                         (define-key map [header-line mouse-1] press)
                                         (define-key map (kbd "RET") press)
                                         map))))
               (agent-workspace-hand-options agent) " ")))

(defface agent-workspace-button '((t :inherit (warning bold)))
  "A raised hand's button."
  :group 'agent-workspace)

(defun agent-workspace--room-hand-line (project entry)
  "The line under a hand ENTRY in PROJECT's room:
its buttons while it's raised, what you answered from here, else
nothing."
  (let ((indent (make-string agent-workspace--room-indent ?\s)))
    (cond
     ((plist-get entry :answered)
      (concat indent (propertize (format "→ %s (you)" (plist-get entry :answered)) 'face 'shadow)))
     ((when-let* ((agent (agent-workspace-agent (plist-get entry :agent) project))
                  (buttons (agent-workspace--hand-buttons agent (plist-get entry :ask))))
        (concat indent buttons (propertize "   A: answer, a: the next hand" 'face 'shadow)))))))

;; ====== THE COMMANDS ======

(defun agent-workspace-answer ()
  "Answer the raised hand of the agent here (else the next one):
its options picked from, or, for a question in its session with a free
answer, your own typed.  Its hand changed while you pick: nothing
answered, said."
  (interactive)
  ;; On the pulse or the monitors' bar (no agent), the next hand.
  (let ((agent (unless (or (bound-and-true-p agent-workspace--pulse-of)
                           (bound-and-true-p agent-workspace--monitors-of))
                 (agent-workspace--current))))
    (unless (and agent (eq (agent-workspace-agent-state agent) 'hand))
      (agent-workspace-next-hand)
      (setq agent (agent-workspace--current)))
    (unless (eq (agent-workspace-agent-state agent) 'hand)
      (user-error "No hand raised"))
    (let* ((options (agent-workspace-hand-options agent))
           (free (and (agent-workspace-hand-takes-text-p agent) t))
           ;; The hand asked: one asked meanwhile (output read as the prompt
           ;; waits) isn't answered with what you picked for this one.
           (key (agent-workspace--ask-key (agent-workspace-agent-ask agent)))
           (label (completing-read (format "%s %s%s: " (agent-workspace-agent-name agent)
                                           (agent-workspace-state-text agent)
                                           (if free " (or your own answer)" ""))
                                   (mapcar #'car options) nil (not free) nil nil (caar options))))
      (if (or (assoc label options) (not free))
          (agent-workspace-hand-answer agent label key)
        (agent-workspace-hand-answer-text agent label key)))))

(provide 'agent-workspace-hands)

;;; agent-workspace-hands.el ends here
