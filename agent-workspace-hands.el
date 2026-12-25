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
;;
;; A hand's questions, one or several, each with its options, are read
;; with `agent-workspace-hand-questions', answered all at once with
;; `agent-workspace-hand-answer-questions' or declined with
;; `agent-workspace-hand-decline-questions': from Lisp, for elsewhere (a
;; chat on your phone), its key (`agent-workspace-hand-key') saying which
;; hand.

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
(declare-function agent-workspace--room-feed "agent-workspace-room")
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
;; option, or your own words; several, all at once (A HAND'S QUESTIONS).

(defun agent-workspace--permission-asked (agent)
  "AGENT's raised hand's questions asked as a permission, or nil.
\(QUESTIONS . FIELD): QUESTIONS their alists, as
`agent-workspace--permission-questions' gives them, FIELD the response's
field their answers go in (its kind's :question-permission).  nil if its
hand isn't raised for them."
  (when-let* (((eq (agent-workspace-agent-state agent) 'hand))
              (questions (plist-get (agent-workspace-agent-ask agent) :questions))
              (field (agent-workspace--kind-get (agent-workspace-agent-kind agent) :question-permission)))
    (cons questions field)))

(defun agent-workspace--permission-question (agent)
  "AGENT's raised hand's one question asked as a permission, or nil.
\(QUESTION . FIELD): QUESTION its alist, FIELD the response's field its
answer goes in (its kind's :question-permission).  nil if its hand isn't
raised for one, or for several."
  (when-let* ((asked (agent-workspace--permission-asked agent))
              ((null (cdar asked))))
    (cons (caar asked) (cdr asked))))

(defun agent-workspace--permission-questions-answer (agent answers)
  "AGENT's questions asked as a permission answered with ANSWERS.
ANSWERS: ((INDEX . ANSWER)...), INDEX a question's, from 0, as a string,
ANSWER a string.  Its Submit (its permission's first button, but one
labelled Submit) pressed, as in its session, with ANSWERS in the
response's field (`agent-workspace--permission-asked'):
{\"answers\": {\"0\": \"Rebuild\", \"1\": \"main, next\"}}.  A user error,
nothing answered, if it no longer asks."
  (let* ((name (agent-workspace-agent-name agent))
         (field (cdr (or (agent-workspace--permission-asked agent)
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
                         (mapcar (lambda (answer) (cons (intern (car answer)) (cdr answer))) answers))
                   response))))
      (agent-ui-press-permission buffer submit))))

(defun agent-workspace--permission-question-answer (agent answer)
  "AGENT's one question asked as a permission answered with ANSWER.
ANSWER a string: {\"answers\": {\"0\": ANSWER}}.  A user error, nothing
answered, if it no longer asks one."
  (unless (agent-workspace--permission-question agent)
    (user-error "%s no longer asks that: nothing answered" (agent-workspace-agent-name agent)))
  (agent-workspace--permission-questions-answer agent (list (cons "0" answer))))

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

;; ====== A HAND'S QUESTIONS ======
;; Its questions read, each with its options, then all answered at once:
;; from Lisp, for a place the room's buttons don't reach (a chat on your
;; phone). A question in its session (agent-shell's form) of any number of
;; questions, or questions asked as a permission (Qwen Code's).

(defun agent-workspace-hand-key (agent)
  "AGENT's raised hand's key, or nil if its hand isn't raised.
A string no other hand has, as \"18c2f1a3b4c5d.12\": given to
`agent-workspace-hand-answer', `agent-workspace-hand-answer-text' or
`agent-workspace-hand-answer-questions', it answers only that hand."
  (when (eq (agent-workspace-agent-state agent) 'hand)
    (agent-workspace--ask-key (agent-workspace-agent-ask agent))))

(defun agent-workspace--recommended-p (label)
  "Non-nil if an option's LABEL says it's the one recommended.
As Claude Code's AskUserQuestion says it: \"Rebuild (Recommended)\"."
  (let ((case-fold-search t))
    (and (string-match-p "(recommended)[[:space:]]*\\'" label) t)))

(defun agent-workspace--session-questions (agent)
  "AGENT's question in its session, as `agent-workspace-hand-questions'.
Its fields (`agent-workspace--session-question-fields'), each a question
but one of a type `agent-shell' can't show; a boolean's options Yes
\(t) and No (:false)."
  (when-let* ((question (agent-workspace--session-question agent)))
    (let* ((elicitation (cadr question))
           (fields (seq-remove (lambda (field) (eq (alist-get :type field) 'unsupported))
                               (agent-workspace--session-question-fields elicitation))))
      (mapcar
       (lambda (field)
         (let ((type (alist-get :type field)))
           (list :key (alist-get :key field)
                 :title (alist-get :title field)
                 ;; One question: the form's message is it (Claude Code's).
                 :question (or (alist-get :description field)
                               (and (null (cdr fields)) (alist-get :message elicitation))
                               (alist-get :title field))
                 :type type
                 :options (if (eq type 'boolean)
                              (list (list :label "Yes" :value t) (list :label "No" :value :false))
                            (mapcar (lambda (option)
                                      (let ((label (format "%s" (or (alist-get :title option)
                                                                    (alist-get :value option)))))
                                        (list :label label
                                              :value (alist-get :value option)
                                              :description (alist-get :description option)
                                              :recommended (agent-workspace--recommended-p label))))
                                    (alist-get :options field)))
                 :multiple (eq type 'multi-select)
                 :free (and (or (alist-get :custom-key field) (memq type '(string number integer))) t))))
       fields))))

(defun agent-workspace--permission-hand-questions (agent)
  "AGENT's questions asked as a permission, as `agent-workspace-hand-questions'.
Each keyed by its index, as their answers are (\"0\", \"1\"...), an
option's value its label, each taking a free answer."
  (when-let* ((questions (car (agent-workspace--permission-asked agent))))
    (cl-loop
     for question in questions
     for index from 0
     collect (let ((multiple (eq (alist-get 'multiSelect question) t))
                   (options (append (alist-get 'options question) nil)))
               (list :key (number-to-string index)
                     :title (alist-get 'header question)
                     :question (alist-get 'question question)
                     :type (cond ((null options) 'string) (multiple 'multi-select) (t 'single-select))
                     :options (mapcar (lambda (option)
                                        (let ((label (format "%s" (alist-get 'label option))))
                                          (list :label label
                                                :value label
                                                :description (alist-get 'description option)
                                                :recommended (agent-workspace--recommended-p label))))
                                      options)
                     :multiple (and options multiple)
                     :free t)))))

(defun agent-workspace-hand-questions (agent)
  "AGENT's raised hand's questions, each with its options, or nil.

AGENT's raised hand's questions: its question in its session
\(agent-shell's form: Claude Code's AskUserQuestion's, an MCP server's),
one or several, or its questions asked as a permission (Qwen Code's).
Nil if it asks none: its hand down, raised for a permission or for a
question on its canvas.  Each a plist:

  (:key \"question_0\"            what its answer is given with
   :title \"Next\"                its header, or nil
   :question \"Restore or rebuild?\"
   :type single-select          or multi-select, string, number,
                                integer, boolean
   :options ((:label \"Rebuild (Recommended)\" :value \"Rebuild (Recommended)\"
              :description \"From scratch\" :recommended t)
             ...)
   :multiple nil                non-nil: several options picked
   :free t)                     non-nil: your own words taken (its
                                \"Other\", a text or number field)

Answer them with `agent-workspace-hand-answer-questions'."
  (or (agent-workspace--session-questions agent)
      (agent-workspace--permission-hand-questions agent)))

(defun agent-workspace--answer-number (heading text)
  "TEXT, the answer to the number question HEADING, as a number.
A user error if it isn't one: \"3\" is 3, \"2.5\" 2.5."
  (if (string-match-p "\\`[-+]?\\(?:[0-9]+\\.?[0-9]*\\|\\.[0-9]+\\)\\(?:[eE][-+]?[0-9]+\\)?\\'" text)
      (string-to-number text)
    (user-error "\"%s\" takes a number, not %s: nothing answered" heading text)))

(defun agent-workspace--question-answer (question answer)
  "QUESTION's ANSWER, read: (:pick PICK :labels LABELS :text TEXT).

QUESTION a plist of `agent-workspace-hand-questions', ANSWER as
`agent-workspace-hand-answer-questions' takes one: an option's label or
value, else its free answer; for a multi-select, a list of them.  PICK
the value of the option picked (a list of them for a multi-select, the
number for a number question), LABELS what's shown for it, TEXT the free
answer (a multi-select's several joined by \", \").  A user error if
ANSWER is none, or not one QUESTION takes.

  (agent-workspace--question-answer
   \\='(:key \"question_0\" :title \"Next\" :type single-select :free t
     :options ((:label \"Restore\" :value \"Restore\")))
   \"Rebase first\")
  => (:pick nil :labels nil :text \"Rebase first\")"
  (let* ((heading (or (plist-get question :title) (plist-get question :question) (plist-get question :key)))
         (items (seq-keep (lambda (item)
                            (cond ((numberp item) (number-to-string item))
                                  ((stringp item) (unless (string-blank-p item) (string-trim item)))
                                  (t item)))
                          (if (consp answer) answer (list answer))))
         (matched (mapcar (lambda (item)
                            (cons item (seq-find (lambda (option)
                                                   (or (equal (plist-get option :label) item)
                                                       (equal (plist-get option :value) item)))
                                                 (plist-get question :options))))
                          items))
         (picked (delq nil (mapcar #'cdr matched)))
         (texts (mapcar (lambda (entry) (format "%s" (car entry))) (seq-remove #'cdr matched)))
         (text (and texts (string-join texts ", "))))
    (cond ((null items)
           (user-error "No answer to \"%s\": nothing answered" heading))
          ((and (cdr items) (not (plist-get question :multiple)))
           (user-error "\"%s\" takes one answer, not %d: nothing answered" heading (length items)))
          ((and texts (not (plist-get question :free)))
           (user-error "\"%s\" has no option %s (%s): nothing answered" heading (car texts)
                       (mapconcat (lambda (option) (plist-get option :label)) (plist-get question :options) ", "))))
    (pcase (plist-get question :type)
      ('string (list :pick nil :labels nil :text text))
      ((or 'number 'integer)
       (list :pick (agent-workspace--answer-number heading text) :labels (list text) :text nil))
      (_ (list :pick (if (plist-get question :multiple)
                         (mapcar (lambda (option) (plist-get option :value)) picked)
                       (plist-get (car picked) :value))
               :labels (mapcar (lambda (option) (plist-get option :label)) picked)
               :text text)))))

(defun agent-workspace--answer-shown (answer)
  "A read ANSWER (`agent-workspace--question-answer') as one line of text:
its labels, then its free answer, \"main, next, a branch of mine\"."
  (string-join (append (plist-get answer :labels) (and (plist-get answer :text) (list (plist-get answer :text))))
               ", "))

(defun agent-workspace--session-question-values (agent answers)
  "AGENT's question in its session answered with ANSWERS, as its values.
ANSWERS: ((KEY . ANSWER)...), each ANSWER read
\(`agent-workspace--question-answer').  Its values: ((KEY . VALUE)...),
agent-shell's (nil VALUE: none), for `agent-workspace--session-answer':
a select's pick, and its free answer beside it, each cleared when none
\(`agent-shell' starts a select on its first option)."
  (mapcan
   (lambda (field)
     (when-let* ((key (alist-get :key field))
                 (answer (cdr (assoc key answers))))
       (pcase (alist-get :type field)
         ('string (list (cons key (plist-get answer :text))))
         ((or 'number 'integer) (list (cons key (plist-get answer :pick))))
         (_ (cons (cons key (unless (eq (plist-get answer :pick) :false) (plist-get answer :pick)))
                  (when-let* ((custom (alist-get :custom-key field)))
                    (list (cons custom (plist-get answer :text)))))))))
   (agent-workspace--session-question-fields (cadr (agent-workspace--session-question agent)))))

(defun agent-workspace-hand-answer-questions (agent answers &optional key)
  "Answer AGENT's raised hand's questions with ANSWERS, all at once.

Answer AGENT's raised hand's questions (`agent-workspace-hand-questions')
with ANSWERS, submitted as its form's Submit does (questions asked as a
permission: its Submit pressed, the answers in its response), said in
its room.  ANSWERS: ((KEY . ANSWER)...), KEY a question's :key, ANSWER
an option's label or value, else your own words, its free answer; for a
multi-select, a list of them, the options picked and the rest its free
answer.

A user error, nothing answered: a question left unanswered, an answer
it doesn't take (no such option, and no free answer; several, for a
question of one), an answer to no question of its, no question asked,
or with KEY, a hand no longer the one KEY names
\(`agent-workspace-hand-key').

  (agent-workspace-hand-answer-questions
   (agent-workspace-agent \"sam\")
   \\='((\"question_0\" . \"Rebuild\")
     (\"question_1\" \"main\" \"a branch of mine\")))"
  (let ((name (agent-workspace-agent-name agent))
        (ask (agent-workspace-agent-ask agent))
        (questions (agent-workspace-hand-questions agent)))
    (when (and key (not (equal (agent-workspace-hand-key agent) key)))
      (user-error "%s no longer asks that: nothing answered" name))
    (unless questions
      (user-error "%s asks no questions (%s): nothing answered"
                  name (if (eq (agent-workspace-agent-state agent) 'hand)
                           (agent-workspace-state-text agent)
                         "no hand raised")))
    (when-let* ((stray (seq-find (lambda (answer)
                                   (not (seq-find (lambda (question) (equal (plist-get question :key) (car answer)))
                                                  questions)))
                                 answers)))
      (user-error "%s asks no question %s: nothing answered" name (car stray)))
    (let ((read (mapcar (lambda (question)
                          (cons (plist-get question :key)
                                (agent-workspace--question-answer
                                 question (cdr (assoc (plist-get question :key) answers)))))
                        questions)))
      (if (agent-workspace--permission-asked agent)
          (agent-workspace--permission-questions-answer
           agent (mapcar (lambda (entry) (cons (car entry) (agent-workspace--answer-shown (cdr entry)))) read))
        (agent-workspace--session-answer agent (agent-workspace--session-question-values agent read)))
      (agent-workspace--room-answered
       agent ask (mapconcat (lambda (question)
                              (let ((shown (agent-workspace--answer-shown
                                            (cdr (assoc (plist-get question :key) read)))))
                                (format "%s: %s"
                                        (or (plist-get question :title) (plist-get question :question)
                                            (plist-get question :key))
                                        (if (string-search "\n" shown)
                                            (concat (car (split-string shown "\n")) " …")
                                          shown))))
                            questions "; ")))))

(defun agent-workspace-hand-decline-questions (agent &optional key)
  "Decline AGENT's raised hand's questions, answering none.

Decline AGENT's raised hand's questions (`agent-workspace-hand-questions'):
its form's Decline pressed (questions asked as a permission: its Cancel),
said in its room.  A user error, nothing sent, if it asks none, or with
KEY, if it's no longer the hand KEY names (`agent-workspace-hand-key')."
  (let ((name (agent-workspace-agent-name agent))
        (ask (agent-workspace-agent-ask agent)))
    (when (and key (not (equal (agent-workspace-hand-key agent) key)))
      (user-error "%s no longer asks that: nothing declined" name))
    (unless (agent-workspace-hand-questions agent)
      (user-error "%s asks no questions (%s): nothing declined"
                  name (if (eq (agent-workspace-agent-state agent) 'hand)
                           (agent-workspace-state-text agent)
                         "no hand raised")))
    (if (agent-workspace--permission-asked agent)
        (let* ((buffer (agent-workspace-agent-buffer agent))
               (cancel (car (seq-find (lambda (button)
                                        (string-match-p "\\`\\(?:Cancel\\|Decline\\|Reject\\)" (car button)))
                                      (and (buffer-live-p buffer) (agent-ui-permission-buttons buffer))))))
          (unless cancel
            (user-error "%s's questions have no Cancel: go to them" name))
          (agent-ui-press-permission buffer cancel))
      (pcase-let ((`(,state ,elicitation) (agent-workspace--session-question agent)))
        (with-current-buffer (agent-workspace-agent-buffer agent)
          (if (fboundp 'agent-shell-elicitation--respond)
              (agent-shell-elicitation--respond :state state :id (alist-get :id elicitation) :action 'decline)
            (user-error "This agent-shell declines no form from elsewhere: go to %s's" name)))))
    (agent-workspace--room-answered agent ask "declined")))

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
    (when-let* ((buffer (and (agent-workspace--app project) (agent-workspace--room-feed project))))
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
  ;; On the pulse, the flow, scaling or the monitors' bar (no agent), the next hand.
  (let ((agent (unless (or (bound-and-true-p agent-workspace--pulse-of)
                           (bound-and-true-p agent-workspace--flow-pane-of)
                           (bound-and-true-p agent-workspace--scaling-pane-of)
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
