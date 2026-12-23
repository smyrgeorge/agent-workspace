;;; agent-workspace-activity.el --- What each agent did, minute by minute  -*- lexical-binding: t; -*-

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

;; What each agent of a crew did, minute by minute: the minimap's data.
;;
;; From agent-shell's events, never polled: each tool call's kind (read,
;; edit, run, search...) and where (its locations: a file, a line, taken
;; relative to the agent's worktree, so every agent is on the same map of the
;; project); a hand raised (asked you).  A command that only reads (cat,
;; grep, git log: `agent-workspace-reading-commands') counts as read: agents
;; read through their shell as much as through their tools.  Kept in memory,
;; for the longest strip of minutes a lane shows
;; (`agent-workspace--activity-kept'), a minute a bucket of what it did, each
;; tool call counted once; and where it was last, and when: where it is in
;; its turn while it works (`agent-workspace-activity-where').  Its waits on
;; its background work after its turn (the waiting state), from its state's
;; changes: each minute of one counts as a command run, work in its lane.
;; Never saved.
;;
;; Each agent's changed files: the files it writes (agent-shell's
;; file-write), and at its turn's end and whenever its branch changes its
;; branch's changes against the main checkout's branch and its uncommitted
;; files (git, in its worktree; a branch it leaves, its files dropped at
;; once).  A file changed on two branches means a merge conflict later:
;; `agent-workspace-conflicts' (agents on one branch, a reviewer on its
;; builder's, count as one).  Not when one agent's branch contains the
;; other's commits (it merged them, or started from them), unless the other
;; has an uncommitted change to that file, or committed since: with its
;; changed files, git says each agent's commit and the branches' tips its
;; own contains, so drawing the minimap only compares them.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'map)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace-main-branch "agent-workspace-worktree")
(declare-function agent-workspace--stalls-tool-call "agent-workspace-stalls")
(declare-function agent-workspace--stalls-answered "agent-workspace-stalls")
(declare-function agent-workspace--stall-background-p "agent-workspace-stalls")
(defvar agent-workspace-minimap-words-width)

(declare-function agent-shell-subscribe-to "agent-shell")

;; ====== VARIABLES ======

(defcustom agent-workspace-activity-minutes 15
  "How many minutes a lane of the minimap shows, a cell each.
A lane too narrow for its agent's words shows more, as many as fit
\(see `agent-workspace-minimap-words-width'); each agent's activity is
kept for the most it can show (`agent-workspace--activity-kept')."
  :type 'natnum
  :group 'agent-workspace)

(defcustom agent-workspace-reading-commands
  '("cat" "bat" "head" "tail" "less" "more" "nl" "wc" "ls" "tree" "file" "stat" "pwd" "echo"
    "grep" "egrep" "fgrep" "rg" "ag" "jq" "diff" "cmp"
    ("sed" "-i" "--in-place")
    ("find" "-delete" "-exec" "-execdir" "-ok" "-okdir" "-fprint" "-fprint0" "-fprintf" "-fls")
    "git log" "git show" "git diff" "git status" "git blame" "git grep" "git ls-files"
    "bd show" "bd list" "bd ready" "bd search")
  "Commands that only read: an agent running one reads, in its minimap lane.

Commands that only read: an agent running one reads, in its minimap lane
\(else it runs a command).  Each a command's name (\"cat\", /bin/cat too),
or its name and subcommand (\"git log\", git's -C DIR and other options
before it skipped); or a list (COMMAND OPTION...), the options that make it
write (\"sed\" \"-i\"): one of them among its words, it runs.  An option of
a letter is found in a cluster too (sed -ni, -i.bak).

A command line reads when every command in it does (a pipeline, a list:
cat a.el | head, cd src && rg x), a cd aside.  Writing into a file
\(> or >>, not /dev/null), a here-document, a substitution ($(...)) or a
command left in the background, it runs."
  :type '(repeat (choice (string :tag "Command")
                         (cons :tag "Command and the options that make it write"
                               string (repeat string))))
  :group 'agent-workspace)

(defvar agent-workspace--activity (make-hash-table :test #'eq :weakness 'key)
  "Each agent's activity:
a plist, :minutes ((MINUTE (CALL . KIND)...)...), the latest first,
MINUTE a minute's number (`float-time' / 60), then what it did in it, the
latest first: KIND read, edit, run or asked, CALL the tool call's id (nil:
a hand raised, each counted); :location (FILE . LINE), where it was last,
in this turn or one before; :located, when (a `float-time'); :changed,
the files it changed (relative to its worktree), :uncommitted, those of
them not committed; :head, its branch's commit (nil on no branch), and
:contains, the commits of the branches its own contains, as git last
worked them out; :waits ((START . END)...),
its waits on its background work, the latest first, END nil while it
waits.")

(defconst agent-workspace--tool-kinds
  '(("read" . read) ("search" . read) ("fetch" . read) ("think" . read)
    ("edit" . edit) ("delete" . edit) ("move" . edit)
    ("execute" . run))
  "A tool call's kind (ACP's) as an activity.")

(defconst agent-workspace--activity-order '(asked edit run read)
  "A minute's kinds done as many times as each other, in this order.")

;; ====== A COMMAND THAT ONLY READS ======

(defun agent-workspace--shell-commands (line)
  "LINE, a shell command line, as its commands: a list of their words.

LINE, a shell command line, as its commands, each a list of its words,
quotes and escapes taken off: \"cd src && rg -n x a.el | head -5\" is
\((\"cd\" \"src\") (\"rg\" \"-n\" \"x\" \"a.el\") (\"head\" \"-5\")).  A
redirection from a file, to /dev/null or to another descriptor (2>&1)
left out.  nil when it may do what its words don't say: a redirection
into a file, a here-document, a substitution ($(...), backquotes, <(...)),
a command left in the background (&)."
  (catch 'agent-workspace--shell
    (let ((i 0) (end (length line)) (commands nil) (words nil) (word nil)
          ;; A redirection's file to come: `out' (into it) or `in'.
          (redirect nil))
      (cl-labels ((fail () (throw 'agent-workspace--shell nil))
                  (next () (and (< (1+ i) end) (aref line (1+ i))))
                  (add (text) (setq word (concat word text)))
                  (end-word ()
                    (when word
                      (pcase redirect
                        ('out (unless (member word '("/dev/null" "/dev/stdout" "/dev/stderr")) (fail)))
                        ('nil (push word words)))
                      (setq word nil redirect nil)))
                  (end-command ()
                    (end-word)
                    (when redirect (fail))
                    (when words (push (nreverse words) commands))
                    (setq words nil))
                  ;; A redirection: the descriptor before it (2>) dropped.
                  (redirection ()
                    (if (and word (string-match-p "\\`[0-9]+\\'" word)) (setq word nil) (end-word)))
                  ;; >&2, <&0, >&-: to another descriptor, no file.
                  (descriptor ()
                    (let ((from i))
                      (while (and (next) (or (<= ?0 (next) ?9) (eq (next) ?-)))
                        (setq i (1+ i)))
                      (> i from))))
        (while (< i end)
          (let ((c (aref line i)))
            (cond
             ((eq c ?')
              (let ((close (or (string-search "'" line (1+ i)) (fail))))
                (add (substring line (1+ i) close))
                (setq i close)))
             ((eq c ?\")
              (add "")
              (while (not (eq (next) ?\"))
                (setq i (1+ i))
                (let ((d (or (and (< i end) (aref line i)) (fail))))
                  (cond ((and (eq d ?\\) (memq (next) '(?\" ?\\ ?$ ?` ?\n)))
                         (setq i (1+ i))
                         (unless (eq (aref line i) ?\n) (add (string (aref line i)))))
                        ((or (eq d ?`) (and (eq d ?$) (eq (next) ?\()))
                         (fail))
                        (t (add (string d))))))
              (setq i (1+ i)))
             ((eq c ?\\)
              (setq i (1+ i))
              (when (and (< i end) (not (eq (aref line i) ?\n)))
                (add (string (aref line i)))))
             ((and (eq c ?#) (not word))
              (setq i (1- (or (string-search "\n" line i) end))))
             ((memq c '(?\s ?\t)) (end-word))
             ((memq c '(?\n ?\; ?\( ?\))) (end-command))
             ((eq c ?|)
              (when (memq (next) '(?| ?&)) (setq i (1+ i)))
              (end-command))
             ((eq c ?&)
              (pcase (next)
                (?& (setq i (1+ i)) (end-command))
                (?> (end-word)
                    (setq i (1+ i))
                    (when (eq (next) ?>) (setq i (1+ i)))
                    (setq redirect 'out))
                (_ (fail))))
             ((eq c ?>)
              (redirection)
              (when (memq (next) '(?> ?|)) (setq i (1+ i)))
              (if (eq (next) ?&)
                  (setq i (1+ i) redirect (unless (descriptor) 'out))
                (setq redirect 'out)))
             ((eq c ?<)
              (redirection)
              (pcase (next)
                (?< (setq i (1+ i))
                    (unless (eq (next) ?<) (fail))
                    (setq i (1+ i) redirect 'in))
                (?& (setq i (1+ i))
                    (unless (descriptor) (fail)))
                ((or ?\( ?>) (fail))
                (_ (setq redirect 'in))))
             ((eq c ?`) (fail))
             ((and (eq c ?$) (eq (next) ?\()) (fail))
             (t (add (string c)))))
          (setq i (1+ i)))
        (end-command)
        (nreverse commands)))))

(defun agent-workspace--subcommand (args)
  "The subcommand in a command's ARGS: the first that isn't an option.
\(\"-C\" \"src\" \"--no-pager\" \"log\" \"-5\") is \"log\": git's -C and -c
take the word after them."
  (while (and args (string-prefix-p "-" (car args)))
    (setq args (if (member (car args) '("-C" "-c")) (cddr args) (cdr args))))
  (car args))

(defun agent-workspace--option-p (word option)
  "Non-nil if WORD, a command's, is its OPTION.
A long one (--in-place) or a word (-delete) as it is, a long one with its
value too (--in-place=.bak); one of a letter (-i) in a cluster too, or
with its value (-ni, -i.bak)."
  (let ((case-fold-search nil))
    (cond ((string-prefix-p "--" option)
           (or (equal word option) (string-prefix-p (concat option "=") word)))
          ((= (length option) 2)
           (string-match-p (concat "\\`-[[:alpha:]]*" (regexp-quote (substring option 1))) word))
          (t (equal word option)))))

(defun agent-workspace--reading-p (words)
  "Non-nil if the command WORDS only reads (`agent-workspace-reading-commands').
WORDS its name and arguments: (\"git\" \"-C\" \"src\" \"log\"), (\"/bin/cat\"
\"a.el\")."
  (let ((name (file-name-nondirectory (car words))))
    (seq-some (lambda (entry)
                (pcase-let* ((`(,command . ,options) (ensure-list entry))
                             (`(,program ,subcommand) (split-string command)))
                  (and (equal name program)
                       (or (null subcommand) (equal (agent-workspace--subcommand (cdr words)) subcommand))
                       (not (seq-some (lambda (word)
                                        (seq-some (lambda (option) (agent-workspace--option-p word option)) options))
                                      (cdr words))))))
              agent-workspace-reading-commands)))

(defun agent-workspace--command-reads-p (line)
  "Non-nil if the shell command LINE only reads.

Non-nil if the shell command LINE only reads: each of its commands one of
`agent-workspace-reading-commands' (variables set before it aside), or a
cd, one at least.  \"cd src && rg -n x | head\" and \"sed -n 1,9p a.el\"
read; \"sed -i s/a/b/ a.el\", \"make\" and \"echo x > a.el\" don't."
  (when-let* ((commands (seq-remove
                         (lambda (words) (equal (car words) "cd"))
                         (delq nil (mapcar (lambda (words)
                                             (seq-drop-while (lambda (word)
                                                               (string-match-p "\\`[A-Za-z_][A-Za-z0-9_]*=" word))
                                                             words))
                                           (agent-workspace--shell-commands line))))))
    (seq-every-p #'agent-workspace--reading-p commands)))

(defun agent-workspace--tool-command (tool-call)
  "The shell command TOOL-CALL (agent-shell's) runs, or nil.
Its raw input's command (Claude Code's Bash: \"cat a.el\"; a list, as
it's run: (\"rg\" \"x\"), (\"bash\" \"-lc\" \"cat a.el\")), else its title."
  (let* ((input (map-elt tool-call :raw-input))
         (command (and (consp input) (or (alist-get 'command input) (alist-get 'command_line input)))))
    (cond ((stringp command) command)
          ((and (or (consp command) (vectorp command)) (seq-every-p #'stringp command))
           (if (and (> (length command) 2) (member (elt command 1) '("-c" "-lc")))
               (elt command 2)
             (mapconcat #'shell-quote-argument command " ")))
          ((stringp (map-elt tool-call :title)) (map-elt tool-call :title)))))

(defun agent-workspace--tool-kind (tool-call)
  "TOOL-CALL's (agent-shell's) kind as an activity: read, edit, run, or nil.
ACP's (`agent-workspace--tool-kinds'); a command that only reads
\(`agent-workspace--command-reads-p'), unless left in the background, read."
  (let ((kind (cdr (assoc (map-elt tool-call :kind) agent-workspace--tool-kinds))))
    (if (and (eq kind 'run)
             (not (agent-workspace--stall-background-p tool-call))
             (when-let* ((command (agent-workspace--tool-command tool-call)))
               (agent-workspace--command-reads-p command)))
        'read
      kind)))

;; ====== RECORDING IT ======

(defun agent-workspace--minute (&optional time)
  "TIME's minute (default: now): its number."
  (floor (or time (float-time)) 60))

(defun agent-workspace-activity (agent)
  "AGENT's activity (see `agent-workspace--activity')."
  (gethash agent agent-workspace--activity))

(defun agent-workspace--activity-kept ()
  "How many minutes of each agent's activity are kept: 27 by default.
The longest strip a lane shows: a lane too narrow for its words shows
cells in their place, and drops them only when they'd get fewer than
`agent-workspace-minimap-words-width' columns, so its strip is at most
that many longer than `agent-workspace-activity-minutes'."
  (+ agent-workspace-activity-minutes agent-workspace-minimap-words-width))

(defun agent-workspace--did (agent kind &optional location call)
  "AGENT did KIND now (read, edit, run, asked), at LOCATION (FILE . LINE).

AGENT did KIND now (read, edit, run, asked), at LOCATION (FILE . LINE),
FILE relative to its worktree; its old minutes forgotten.  CALL, the tool
call that did it (its id): counted once a minute, as its latest KIND (a
command's first update may say only \"Terminal\", its command line coming
after); nil, counted each time."
  (let* ((activity (agent-workspace-activity agent))
         (minute (agent-workspace--minute))
         (minutes (seq-filter (lambda (entry) (> (car entry) (- minute (agent-workspace--activity-kept))))
                              (plist-get activity :minutes))))
    (unless (eql (caar minutes) minute)
      (push (list minute) minutes))
    (if-let* ((counted (and call (assoc call (cdar minutes)))))
        (setcdr counted kind)
      (push (cons call kind) (cdar minutes)))
    (setq activity (plist-put activity :minutes minutes))
    (when location
      (setq activity (plist-put (plist-put activity :location location) :located (float-time))))
    (puthash agent activity agent-workspace--activity)
    (agent-workspace--changed agent 'activity)))

(defun agent-workspace--activity-state-h (agent old new)
  "AGENT's state changed from OLD to NEW: its waits on its background work.
A wait starts as it waits (NEW `waiting') and ends as it no longer does;
those ended before its kept minutes forgotten.  In
`agent-workspace-state-change-functions'."
  (when (or (eq new 'waiting) (eq old 'waiting))
    (let* ((activity (agent-workspace-activity agent))
           (now (float-time))
           (since (* 60 (- (agent-workspace--minute now) (agent-workspace--activity-kept) -1)))
           (waits (seq-filter (lambda (wait) (or (null (cdr wait)) (>= (cdr wait) since)))
                              (plist-get activity :waits))))
      (when (and (eq old 'waiting) waits (null (cdar waits)))
        (setcdr (car waits) now))
      (when (eq new 'waiting)
        (push (cons now nil) waits))
      (puthash agent (plist-put activity :waits waits) agent-workspace--activity))))

(defun agent-workspace-activity-where (agent)
  "Where AGENT is in its turn:
\(FILE . LINE), its last tool call's with a file, if it came in this turn
\(since it started: `agent-workspace-agent-since', a prompt sent); nil
before its turn's first file, and at rest (done, at the desk: no turn).
Where it was last, whatever the turn: its activity's :location."
  (when-let* ((since (agent-workspace-agent-since agent))
              (activity (agent-workspace-activity agent))
              (located (plist-get activity :located))
              ((>= located since)))
    (plist-get activity :location)))

(defun agent-workspace--relative (agent path)
  "PATH relative to AGENT's worktree, if it's in it; else as it is.
In it by its name first, the file system not asked
\(`file-in-directory-p' is, its truenames and inodes: on a busy machine
it once said no, the path kept whole); else by its truename (a link's
name)."
  (let* ((worktree (agent-workspace-agent-worktree agent))
         (dir (and worktree (file-name-as-directory (expand-file-name worktree))))
         (path (and (stringp path) (expand-file-name path worktree))))
    (cond ((not path) nil)
          ((and dir (or (string-prefix-p dir path) (file-in-directory-p path dir)))
           (file-relative-name path dir))
          (t (abbreviate-file-name path)))))

(defun agent-workspace--tool-location (agent tool-call)
  "Where TOOL-CALL is: (FILE . LINE) from its first location, or nil.
FILE relative to AGENT's worktree."
  (when-let* ((locations (map-elt tool-call :locations))
              (first (if (vectorp locations) (and (> (length locations) 0) (aref locations 0)) (car locations)))
              (file (agent-workspace--relative agent (map-elt first 'path))))
    (cons file (map-elt first 'line))))

(defun agent-workspace--activity-event (agent event)
  "AGENT's session emitted EVENT: what it did, recorded.
Its tool calls and permissions answered told to its stalls too
\(stalls.el: its progress, its commands' times).  A file written is an
edit, the files written in a minute one: the tool call that wrote it
counts as its own."
  (let ((data (alist-get :data event)))
    (pcase (alist-get :event event)
      ('tool-call-update
       (let* ((tool-call (alist-get :tool-call data))
              (kind (agent-workspace--tool-kind tool-call)))
         (agent-workspace--stalls-tool-call agent data)
         (when kind
           (agent-workspace--did agent kind (agent-workspace--tool-location agent tool-call)
                                 (alist-get :tool-call-id data)))))
      ('permission-response
       (agent-workspace--stalls-answered agent data))
      ((or 'permission-request 'elicitation-request)
       (agent-workspace--did agent 'asked))
      ('file-write
       (when-let* ((file (agent-workspace--relative agent (alist-get :path data))))
         (agent-workspace--add-changed agent (list file))
         (agent-workspace--did agent 'edit (cons file nil) 'written)))
      ('turn-complete
       (agent-workspace--branch-changes-later agent)))))

(defun agent-workspace--activity-watch (agent buffer)
  "AGENT's session BUFFER followed for what it does.
In `agent-workspace-session-functions'."
  (agent-shell-subscribe-to
   :shell-buffer buffer
   :on-event (lambda (event)
               (when (eq (agent-workspace-agent-buffer agent) buffer)
                 (agent-workspace--activity-event agent event)))))


;; ====== ITS CHANGED FILES ======

(defvar agent-workspace--changes-since (make-hash-table :test #'eq :weakness 'key)
  "An agent whose changed files git works out:
\(RUN . FILES), RUN its latest run's token (an earlier run's answer is
dropped: its worktree may have moved since), FILES those noted meanwhile
\(a file written), kept with git's answer.")

(defun agent-workspace--main-head (project)
  "The branch PROJECT's main checkout is on, read from its .git/HEAD.

The branch PROJECT's main checkout is on, read from its .git/HEAD (git not
run), or nil (a commit checked out, a .git file)."
  (condition-case nil
      (with-temp-buffer
        (insert-file-contents (expand-file-name ".git/HEAD" project))
        (and (looking-at "ref: refs/heads/\\(.+\\)") (match-string 1)))
    (error nil)))

(defun agent-workspace--branch-changes-later (agent)
  "The files AGENT's worktree changed worked out in the background.

The files AGENT's worktree changed worked out in the background (git,
Emacs not waiting: a big worktree takes a while), then noted as all of
them: its branch's against the main checkout's branch, and its uncommitted
ones (relative to its worktree).  With them, its branch's commit and those
of the branches it contains (`agent-workspace--merged-tips').  Only the
latest run's answer is noted."
  (when-let* ((dir (agent-workspace-agent-worktree agent))
              ((file-directory-p dir)))
    (let* ((project (agent-workspace-agent-project agent))
           (main (or (agent-workspace--main-head project)
                     (condition-case nil (agent-workspace-main-branch project) (error nil))))
           (default-directory dir)
           (token (list 'run))
           (left 0)
           (committed nil)
           (uncommitted nil)
           (tips nil))
      (puthash agent (list token) agent-workspace--changes-since)
      (cl-flet ((run (args note)
                  (setq left (1+ left))
                  (let ((output (generate-new-buffer " *agent-workspace changes*")))
                    (make-process
                     :name "agent-workspace-changes" :buffer output :noquery t :connection-type 'pipe
                     ;; Its index never locked: the agent's own git (git
                     ;; add, at its turn's start) would fail on it.
                     :command (append '("git" "--no-optional-locks") args)
                     :stderr (get-buffer-create " *agent-workspace changes errors*")
                     :sentinel (lambda (process _event)
                                 (unless (process-live-p process)
                                   ;; Its names NUL-separated (-z): as they
                                   ;; are, unquoted, a rename's two apart.
                                   (let ((fields (with-current-buffer output (split-string (buffer-string) "\0" t))))
                                     (kill-buffer output)
                                     (when (eql 0 (process-exit-status process))
                                       (funcall note fields))
                                     (when (= (setq left (1- left)) 0)
                                       (let ((since (gethash agent agent-workspace--changes-since)))
                                         ;; A later run's answer is the one.
                                         (when (eq (car since) token)
                                           (remhash agent agent-workspace--changes-since)
                                           (agent-workspace--note-changes
                                            agent
                                            :changed (append committed uncommitted (cdr since))
                                            :uncommitted (append uncommitted (cdr since))
                                            :head (car tips)
                                            :contains (cdr tips))))))))))))
        (when main
          (run (list "diff" "--name-only" "-z" (concat main "...HEAD"))
               (lambda (fields) (setq committed fields))))
        (run (list "status" "--porcelain" "-z")
             (lambda (fields) (setq uncommitted (agent-workspace--status-files fields))))
        (run (list "for-each-ref" "--merged=HEAD" "--format=%(HEAD)%(objectname)%00" "refs/heads")
             (lambda (fields) (setq tips (agent-workspace--merged-tips fields))))))))

(defun agent-workspace--merged-tips (fields)
  "The commits git for-each-ref's FIELDS name: (HEAD . COMMITS).
Each field the commit of a branch HEAD contains, after a * for the one
checked out, else a space.  HEAD is the checked out one's (nil on no
branch), COMMITS every one's, its own too: (\"86b3\" \"86b3\" \"2e03\")
for \"*86b3\" and \" 2e03\"."
  (let ((tips (delete "" (mapcar #'string-trim fields))))
    (cons (when-let* ((head (seq-find (lambda (tip) (string-prefix-p "*" tip)) tips)))
            (substring head 1))
          (delete-dups (mapcar (lambda (tip) (string-remove-prefix "*" tip)) tips)))))

(defun agent-workspace--status-files (fields)
  "The files git status --porcelain -z's FIELDS name:
each entry XY NAME, a rename's (R) or copy's (C) followed by its old
name, a rename's both changed."
  (let ((files nil))
    (while fields
      (let ((entry (pop fields)))
        (when (> (length entry) 3)
          (push (substring entry 3) files)
          (when (memq (aref entry 0) '(?R ?C))
            (let ((old (pop fields)))
              (when (and old (eq (aref entry 0) ?R))
                (push old files)))))))
    (nreverse files)))

(defun agent-workspace--add-changed (agent files)
  "FILES, just written by AGENT, among its changed ones, uncommitted."
  ;; git working them out meanwhile: kept with its answer.
  (when-let* ((since (gethash agent agent-workspace--changes-since)))
    (setcdr since (append files (cdr since))))
  (let ((activity (agent-workspace-activity agent)))
    (agent-workspace--note-changes
     agent
     :changed (append files (plist-get activity :changed))
     :uncommitted (append files (plist-get activity :uncommitted))
     :head (plist-get activity :head)
     :contains (plist-get activity :contains))))

(cl-defun agent-workspace--note-changes (agent &key changed uncommitted head contains)
  "AGENT's changed files are CHANGED now, UNCOMMITTED those not committed.
HEAD its branch's commit, CONTAINS those of the branches it contains; one
left out, none (see `agent-workspace--activity')."
  (let ((activity (agent-workspace-activity agent))
        ;; Copies: the two lists may share their tail.
        (new (list :changed (delete-dups (copy-sequence changed))
                   :uncommitted (delete-dups (copy-sequence uncommitted))
                   :head head :contains contains)))
    (unless (cl-loop for (key value) on new by #'cddr
                     always (equal value (plist-get activity key)))
      (cl-loop for (key value) on new by #'cddr
               do (setq activity (plist-put activity key value)))
      (puthash agent activity agent-workspace--activity)
      (agent-workspace--changed agent 'activity))))

(defun agent-workspace--activity-branch-h (agent what)
  "AGENT's worktree on another branch (WHAT: `branch'):
the files of the one it left dropped at once, its changed files worked
out again.  In `agent-workspace-change-functions'."
  (when (eq what 'branch)
    ;; A run under way answers for the branch it left: dropped.
    (remhash agent agent-workspace--changes-since)
    (agent-workspace--note-changes agent)
    (agent-workspace--branch-changes-later agent)))


(defun agent-workspace--apart-p (agents)
  "Non-nil if AGENTS are on two branches or more:
agents on one branch (a reviewer on its builder's) count as one, one on
no branch (a commit checked out) as a branch of its own."
  (let ((branches (mapcar #'agent-workspace-agent-branch agents)))
    (> (+ (length (delete-dups (remq nil branches))) (cl-count nil branches)) 1)))

(defun agent-workspace--containers (agent agents)
  "Those of AGENTS whose branch contains AGENT's commits, all of them.
As git last worked them out for each: git not run."
  (when-let* ((head (plist-get (agent-workspace-activity agent) :head)))
    (seq-filter (lambda (other)
                  (and (not (eq other agent))
                       (member head (plist-get (agent-workspace-activity other) :contains))))
                agents)))

(defun agent-workspace-conflicts (&optional project)
  "The files of PROJECT's crew that two branches or more changed apart.

The files of PROJECT's crew that two branches or more changed apart
\(committed there or uncommitted in their worktrees): ((FILE AGENT...)
...), by file, each agent that conflicts with another on it.  Agents on
one branch count as one: a branch can't conflict with itself.  Nor do two
agents when one's branch contains the other's commits, unless the other
has an uncommitted change to the file: that one isn't in the branch."
  (let* ((agents (agent-workspace-agents project))
         (containers (mapcar (lambda (agent) (cons agent (agent-workspace--containers agent agents))) agents))
         (by-file (make-hash-table :test #'equal)))
    (dolist (agent agents)
      (dolist (file (plist-get (agent-workspace-activity agent) :changed))
        (push agent (gethash file by-file))))
    (cl-labels ((within-p (agent other file)
                  (and (memq other (alist-get agent containers))
                       (not (member file (plist-get (agent-workspace-activity agent) :uncommitted)))))
                (conflict-p (agent other file)
                  (and (agent-workspace--apart-p (list agent other))
                       (not (within-p agent other file))
                       (not (within-p other agent file)))))
      (sort (cl-loop for file being the hash-keys of by-file using (hash-values changers)
                     for apart = (seq-filter (lambda (agent)
                                               (seq-some (lambda (other)
                                                           (and (not (eq other agent)) (conflict-p agent other file)))
                                                         changers))
                                             changers)
                     when apart collect (cons file (reverse apart)))
            (lambda (a b) (string< (car a) (car b)))))))

;; ====== ITS LANE ======

(defun agent-workspace--activity-kinds (kinds waited)
  "What was done in a minute, KINDS (read read run...), the most first.

What was done in a minute, KINDS (read read run...), each kind once, the
kind done most first; kinds done as many times as each other in the order
asked, edit, run, read: (read run) for (read run read), (run read) for
\(read run).  WAITED, it waited on its background work: a command more."
  (let ((counts (mapcar (lambda (kind)
                          (cons kind (+ (cl-count kind kinds) (if (and waited (eq kind 'run)) 1 0))))
                        agent-workspace--activity-order)))
    ;; `sort' is stable: as many times, the order's.
    (mapcar #'car (sort (seq-filter (lambda (count) (> (cdr count) 0)) counts)
                        (lambda (a b) (> (cdr a) (cdr b)))))))

(defun agent-workspace-activity-lane (agent &optional now count)
  "AGENT's last COUNT minutes up to NOW.

AGENT's last COUNT minutes (default `agent-workspace-activity-minutes')
up to NOW (a `float-time'), the oldest first: what it did in each, a list
of kinds, the one it did most first (as many times: asked, edit, run,
read); three reads and a command (read run).  nil for none.  A minute it
waited on its background work in counts a command more: (run read) for a
read.  Those past `agent-workspace--activity-kept' forgotten: nil."
  (let* ((now (or now (float-time)))
         (minute (agent-workspace--minute now))
         (activity (agent-workspace-activity agent))
         (minutes (plist-get activity :minutes))
         (waits (plist-get activity :waits)))
    (cl-loop for m from (- minute (or count agent-workspace-activity-minutes) -1) to minute
             collect (agent-workspace--activity-kinds
                      (mapcar #'cdr (cdr (assq m minutes)))
                      (seq-some (lambda (wait) (and (< (car wait) (* 60 (1+ m)))
                                                    (>= (or (cdr wait) now) (* 60 m))))
                                waits)))))

(provide 'agent-workspace-activity)

;;; agent-workspace-activity.el ends here
