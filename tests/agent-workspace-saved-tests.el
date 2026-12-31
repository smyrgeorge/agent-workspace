;;; agent-workspace-saved-tests.el --- Tests for Agent workspace: saved  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-saved.el: the crew's configuration in
;; .agent-shell/agent-workspace/crew.json, per machine. Written when the crew
;; changes (stable, one agent a line, only what differs), read as JSON (never
;; evaluated, a wrong agent said by its place and name, a wrong file said and
;; nothing started), the crew started again from it (fresh, asleep ones
;; asleep, one that can't start saying why, the layout as it was), read again
;; by hand; a crew round-trips. An agent's open panels in it by name, kept as
;; the crew closes, opened again with it. Its favourites: none said, its
;; lead (an older file, as the doom project's, opened as it was); said once
;; marked or unmarked, even none, kept across a restart, read again by hand.
;; Other packages' settings, by package: kept as they are across its
;; writes, closing and opening, set through their API, read again by hand.
;; The project crew file (.agent-workspace/crew.json, committed) under it:
;; a fresh clone's crew, merged agent by agent, key by key, its agents
;; forgotten here in crew.json's removed, saved by its command only, the
;; project's keys alone.
;; In throwaway git repositories;
;; sessions are plain buffers (no agent runs).
;; run.sh: slow (~45 s: stand-in sessions).

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defun agent-workspace-test-saved--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "aws2/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (call-process "git" nil nil nil "init" "-q" "-b" "main")
      (write-region "hello\n" nil "README")
      (call-process "git" nil nil nil "add" "README")
      (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defmacro agent-workspace-test-saved (name &rest body)
  "BODY in a new project NAME (`project'), no crew or app before or after;
sessions plain buffers (`started' lists the agents started); crew.json
written at once (no wait); the app opened, its agents' worktrees waited
for (they're made in the background). Loops wait for you
\(`agent-workspace-loop' nil: a looping agent started again asleep, a new one
not looping), as these tests were written;
agent-workspace-coordinator-dispatch-tests.el tests the default."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-saved--project ,name))
            (default-directory project)
            (agent-workspace-loop nil)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--crew-timers (make-hash-table :test #'equal))
            (agent-workspace--crew-closed (make-hash-table :test #'equal))
            (agent-workspace--crew-kept (make-hash-table :test #'equal))
            (agent-workspace--favourites (make-hash-table :test #'equal))
            (agent-workspace--favourites-project (make-hash-table :test #'equal))
            (agent-workspace--crew-settings (make-hash-table :test #'equal))
            (agent-workspace--crew-project-settings (make-hash-table :test #'equal))
            (agent-workspace--crew-removed (make-hash-table :test #'equal))
            (started nil))
       (ignore started)
       (agent-workspace-test-frame-size 160 40)
       (cl-letf (((symbol-function 'agent-workspace--start)
                  (lambda (agent)
                    (push (agent-workspace-agent-name agent) started)
                    (let ((buffer (get-buffer-create (agent-workspace-buffer-name agent))))
                      (with-current-buffer buffer (setq agent-workspace--agent agent))
                      (setf (agent-workspace-agent-buffer agent) buffer)
                      (agent-workspace--set-state agent 'desk)
                      (agent-workspace--changed agent 'session)
                      buffer)))
                 ((symbol-function 'agent-workspace--stop)
                  (lambda (agent state &rest _)
                    (when (buffer-live-p (agent-workspace-agent-buffer agent))
                      (kill-buffer (agent-workspace-agent-buffer agent)))
                    (setf (agent-workspace-agent-buffer agent) nil)
                    (agent-workspace--set-state agent state)
                    nil))
                 ((symbol-function 'agent-workspace--issues-refresh) #'ignore)
                 ((symbol-function 'agent-workspace-open)
                  (let ((open (symbol-function 'agent-workspace-open)))
                    (lambda (&rest args)
                      (interactive)
                      (prog1 (apply open args) (agent-workspace-test-settled)))))
                 ((symbol-function 'run-at-time)
                  (let ((run-at-time (symbol-function 'run-at-time)))
                    (lambda (time repeat fn &rest args)
                      (if (eq fn #'agent-workspace-crew-save)
                          (progn (apply fn args) nil)
                        (apply run-at-time time repeat fn args))))))
         (unwind-protect (progn ,@body)
           (dolist (project (hash-table-keys agent-workspace--apps))
             (agent-workspace--close-app project))
           (agent-workspace-close-all))))))

(defun agent-workspace-test-saved--path (project)
  "PROJECT's crew.json."
  (expand-file-name ".agent-shell/agent-workspace/crew.json" project))

(defun agent-workspace-test-saved--compact (text)
  "crew.json's TEXT, read as JSON, as one line an agent, one the layout, one
the settings (their false and null null, {} too):
what these tests compare (crew.json is written as jq prints it: its own
test, agent-workspace-saved/as-jq-prints-it); TEXT itself if it isn't a
crew's JSON (a broken file written by a test)."
  (let ((data (ignore-errors (json-parse-string text :object-type 'plist :array-type 'array
                                                :null-object nil :false-object :false))))
    (if (not (and (consp data) (keywordp (car data)) (vectorp (plist-get data :agents))))
        text
      (concat "{\"version\": " (agent-workspace--crew-json (plist-get data :version)) ",\n"
              " \"agents\": ["
              (let ((agents (plist-get data :agents)))
                (if (> (length agents) 0)
                    (concat "\n" (mapconcat (lambda (agent) (concat "  " (agent-workspace--crew-json agent)))
                                            agents ",\n")
                            "\n ")
                  ""))
              "]"
              (if (plist-member data :favourites)
                  (concat ",\n \"favourites\": " (agent-workspace--crew-json (plist-get data :favourites)))
                "")
              (if (plist-member data :layout)
                  (concat ",\n \"layout\": " (agent-workspace--crew-json (plist-get data :layout)))
                "")
              (if (plist-member data :settings)
                  (concat ",\n \"settings\": " (agent-workspace--crew-json (plist-get data :settings)))
                "")
              "}\n"))))

(defun agent-workspace-test-saved--file (project)
  "PROJECT's crew.json's text, or nil, as
`agent-workspace-test-saved--compact' has it."
  (let ((file (agent-workspace-test-saved--path project)))
    (and (file-exists-p file)
         (agent-workspace-test-saved--compact (with-temp-buffer (insert-file-contents file) (buffer-string))))))

(defun agent-workspace-test-saved--write (project text)
  "PROJECT's crew.json now TEXT."
  (let ((file (agent-workspace-test-saved--path project)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert text))))

;; ====== WRITTEN ======

(ert-deftest agent-workspace-saved/its-text ()
  "JSON, one agent a line, in role order then by name; its model only when
not its role's, its mode only when not what it would have anyway (its
role's, else auto); asleep said; the layout."
  (agent-workspace-test-saved "text"
    (let ((sam (agent-workspace-create :role "investigator" :name "sam" :model "opus"))
          (ken (agent-workspace-create :role "builder" :name "ken" :colour "green" :mode "acceptEdits"))
          (ada (agent-workspace-create :role "builder" :name "ada" :mode "plan")))
      (agent-workspace-sleep ken)
      (ignore sam ada)
      (should (equal (agent-workspace-test-saved--compact (agent-workspace-crew-text project))
                     "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\", \"mode\": \"plan\"},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\", \"mode\": \"acceptEdits\", \"asleep\": true},
  {\"name\": \"sam\", \"role\": \"investigator\", \"colour\": \"magenta\", \"model\": \"opus\"}
 ],
 \"layout\": {\"view\": \"stage\", \"activity\": \"folded\", \"selected\": null, \"open\": false, \"minimap\": true},
 \"settings\": {\"messages\": {\"talk\": \"on\", \"sources_off\": []}}}
"))
      ;; JSON indeed, as jq and scripts read it.
      (should (equal (plist-get (json-parse-string (agent-workspace-crew-text project) :object-type 'plist) :version)
                     2))
      ;; Her own mode auto, the one she'd have anyway: not written.
      (setf (agent-workspace-agent-mode ada) "auto")
      (should (string-search "{\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\"}"
                             (agent-workspace-test-saved--compact (agent-workspace-crew-text project))))))
  ;; No agents (all forgotten, its app open): an empty list.
  (agent-workspace-test-saved "text-empty"
    (agent-workspace-open t)
    (should (string-prefix-p "{\n  \"version\": 2,\n  \"agents\": [],\n  \"layout\": {\n"
                             (agent-workspace-crew-text project)))))

(ert-deftest agent-workspace-saved/as-jq-prints-it ()
  "crew.json written as jq . prints it: two spaces an indent, a key a line,
an array's elements a line each, an empty one [], a newline at its end;
an old file, one agent a line, read as it was and written so at the next
change (its room under the stage read, not written: the Activity panel
folded instead); a write changing nothing leaves it as it is
\(doom-pbk.90)."
  (agent-workspace-test-saved "pretty"
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\", \"loop\": true, \"panels\": [\"logs\", \"tests\"]},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\", \"asleep\": true}
 ],
 \"layout\": {\"view\": \"stage\", \"room\": \"bottom\", \"selected\": \"ken\", \"open\": false, \"minimap\": false, \"talk\": \"on\", \"sources_off\": [[\"ci\", \"#reviewer\"]]}}
")
    (cl-letf (((symbol-function 'agent-workspace--dispatch-soon) #'ignore)
              ((symbol-function 'agent-workspace--beads-watch-update) #'ignore))
      (agent-workspace-open t)
      (agent-workspace-recolour (agent-workspace-agent "ken" project) "cyan")
      (let ((text (with-temp-buffer (insert-file-contents (agent-workspace-test-saved--path project)) (buffer-string))))
        (should (equal text "{
  \"version\": 2,
  \"agents\": [
    {
      \"name\": \"ada\",
      \"worker\": true,
      \"role\": \"builder\",
      \"colour\": \"blue\",
      \"asleep\": true,
      \"loop\": true,
      \"panels\": [
        \"logs\",
        \"tests\"
      ]
    },
    {
      \"name\": \"ken\",
      \"role\": \"builder\",
      \"colour\": \"cyan\",
      \"asleep\": true
    }
  ],
  \"layout\": {
    \"view\": \"stage\",
    \"activity\": \"folded\",
    \"selected\": \"ken\",
    \"open\": false,
    \"minimap\": false
  },
  \"settings\": {
    \"messages\": {
      \"talk\": \"on\",
      \"sources_off\": [
        [
          \"ci\",
          \"#reviewer\"
        ]
      ]
    }
  }
}
"))
        ;; As jq prints it.
        (when (executable-find "jq")
          (should (equal (with-temp-buffer
                           (call-process "jq" (agent-workspace-test-saved--path project) t nil ".")
                           (buffer-string))
                         text)))
        ;; A write changing nothing: the file as it was.
        (set-file-times (agent-workspace-test-saved--path project) (time-subtract nil 100))
        (let ((before (file-attribute-modification-time (file-attributes (agent-workspace-test-saved--path project)))))
          (agent-workspace-crew-save project)
          (should (equal (file-attribute-modification-time (file-attributes (agent-workspace-test-saved--path project)))
                         before)))))))

(ert-deftest agent-workspace-saved/written-when-the-crew-changes ()
  "Made, recoloured, put to sleep, woken, forgotten: written, in
.agent-shell/agent-workspace/crew.json, nothing in .agent-workspace/; a
state alone (working, done): not."
  (agent-workspace-test-saved "written"
    (let ((ada (agent-workspace-create :role "builder" :name "ada")))
      (should (string-search "{\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\"}"
                             (agent-workspace-test-saved--file project)))
      (should-not (file-exists-p (expand-file-name ".agent-workspace" project)))
      (agent-workspace-recolour ada "cyan")
      (should (string-search "\"colour\": \"cyan\"" (agent-workspace-test-saved--file project)))
      (agent-workspace-sleep ada)
      (should (string-search "\"asleep\": true" (agent-workspace-test-saved--file project)))
      (agent-workspace-wake ada)
      (should-not (string-search "\"asleep\"" (agent-workspace-test-saved--file project)))
      (let ((before (file-attribute-modification-time (file-attributes (agent-workspace-test-saved--path project)))))
        (agent-workspace--set-state ada 'working)
        (agent-workspace--set-state ada 'done)
        (should (equal (file-attribute-modification-time (file-attributes (agent-workspace-test-saved--path project)))
                       before)))
      (agent-workspace-create :role "builder" :name "ken")
      (agent-workspace-forget ada 'keep)
      (should-not (string-search "ada" (agent-workspace-test-saved--file project)))
      (should (string-search "ken" (agent-workspace-test-saved--file project))))))

(ert-deftest agent-workspace-saved/role-files-checked-once ()
  "Four agents with a role: crew.json written, the role files checked once,
not once for each agent."
  (agent-workspace-test-saved "roles-once"
    (dolist (name '("ada" "ken" "liz" "max"))
      (agent-workspace-create :role "builder" :name name))
    (let ((check (symbol-function 'agent-workspace--roles-check))
          ;; However slow the machine.
          (agent-workspace--roles-fresh 600)
          (checks 0))
      (cl-letf (((symbol-function 'agent-workspace--roles-check)
                 (lambda (&rest args) (cl-incf checks) (apply check args))))
        (agent-workspace-crew-save project))
      (should (= checks 1))
      (should (string-search "max" (agent-workspace-test-saved--file project))))))

(ert-deftest agent-workspace-saved/closing-keeps-it ()
  "Closing the crew leaves crew.json as it was (every agent in it, none asleep
that wasn't); a write still to come is done first."
  (agent-workspace-test-saved "closing"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-create :role "builder" :name "ken")
    (let ((text (agent-workspace-test-saved--file project)))
      (agent-workspace-close project)
      (should (equal (agent-workspace-test-saved--file project) text))))
  ;; Debounced for real: closing flushes it.
  (agent-workspace-test-saved "flushed"
    (cl-letf* ((run-at-time (symbol-function 'run-at-time))
               ((symbol-function 'run-at-time)
                (lambda (&rest _) (funcall run-at-time 3600 nil #'ignore))))
      (agent-workspace-create :role "builder" :name "ada")
      (should-not (agent-workspace-test-saved--file project))
      (agent-workspace-close project)
      (should (string-search "ada" (agent-workspace-test-saved--file project))))))

(ert-deftest agent-workspace-saved/nothing-written-once-closed ()
  "Closed with its app still open: whatever changes after (an agent
selected, the minimap hidden) writes nothing, crew.json keeping every agent;
a new agent made there, a new crew, written again (doom-51z.15)."
  (agent-workspace-test-saved "closed-app-open"
    (agent-workspace-open t)
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-create :role "builder" :name "ken")
    (let ((text (agent-workspace-test-saved--file project)))
      (should (string-search "ken" text))
      (agent-workspace-close project)
      (should (agent-workspace--app project))
      (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
      (agent-workspace-crew-save project)
      (should (equal (agent-workspace-test-saved--file project) text)))
    (agent-workspace-create :role "builder" :name "sam")
    (should (string-search "sam" (agent-workspace-test-saved--file project)))))

;; ====== READ ======

(ert-deftest agent-workspace-saved/read-as-json ()
  "Read as JSON, never evaluated: what isn't JSON, or isn't a crew (an
object with a list of agents), is said, nothing run; no file, nothing."
  (agent-workspace-test-saved "read"
    (dolist (case '(("(progn (setq agent-workspace-test-aws2-evaluated t))\n" . "crew.json: not a crew: not JSON (line 1)")
                    ("{\"agents\": [\n  {\"name\": \"ada\",}\n]}\n" . "crew.json: not a crew: not JSON (line 2)")
                    ("{\"agents\": []} trailing\n" . "crew.json: not a crew: not JSON (line 1)")
                    ("[{\"name\": \"ada\", \"role\": \"builder\"}]\n" . "crew.json: not a crew: not a JSON object")
                    ("{}\n" . "crew.json: not a crew: not a JSON object")
                    ("{\"version\": 2}\n" . "crew.json: not a crew: its \"agents\" aren't a list")
                    ("{\"agents\": {\"name\": \"ada\"}}\n" . "crew.json: not a crew: its \"agents\" aren't a list")))
      (agent-workspace-test-saved--write project (car case))
      (should (equal (agent-workspace-crew-read project) (list nil (cdr case)))))
    (should-not (boundp 'agent-workspace-test-aws2-evaluated))
    (should-not (agent-workspace-crew-read (agent-workspace-test-saved--project "none")))))

(ert-deftest agent-workspace-saved/a-wrong-file-starts-nothing ()
  "SPC o w with a crew.json that isn't JSON or isn't a crew: said, no agent
started, the file kept as it is for you to mend (the minimap hidden, the
talk switched meanwhile: nothing written); an agent made: written again."
  (dolist (text '("(agent-workspace-crew :agents ((:name \"ada\" :role \"builder\")))\n"
                  "{\"agents\": {\"name\": \"ada\", \"role\": \"builder\"}}\n"))
    (agent-workspace-test-saved "wrong-file"
      (agent-workspace-test-saved--write project text)
      (let ((warned nil))
        (cl-letf (((symbol-function 'display-warning) (lambda (_type message &rest _) (push message warned))))
          (agent-workspace-open t))
        (should (= (length warned) 1))
        (should (string-prefix-p "crew.json: not a crew: " (car warned))))
      (should-not (agent-workspace-agents project))
      (with-current-buffer (agent-workspace--issues-buffer project)
        (agent-workspace-minimap-toggle))
      (agent-workspace-crew-save project)
      (should (equal (agent-workspace-test-saved--file project) text))
      (agent-workspace-create :role "builder" :name "ken")
      (should (string-search "\"name\": \"ken\"" (agent-workspace-test-saved--file project))))))

(ert-deftest agent-workspace-saved/a-wrong-agent-left-out ()
  "A wrong agent entry is left out, said by its place and name; the others
read; an unknown key said, ignored."
  (agent-workspace-test-saved "wrong"
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\"},
  {\"name\": \"Bad Name\", \"role\": \"builder\"},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"gold\"},
  {\"name\": \"sam\", \"role\": \"investigator\", \"mode\": \"yolo\"},
  {\"name\": \"ada\", \"role\": \"scribe\"},
  {\"name\": \"tim\"},
  \"una\",
  {\"name\": \"vic\", \"role\": \"builder\", \"asleep\": \"yes\"},
  {\"name\": \"wes\", \"role\": \"builder\", \"kind\": \"robot\"},
  {\"name\": \"xan\", \"role\": \"builder\", \"model\": 4},
  {\"name\": \"yan\", \"role\": \"builder\", \"loop\": false, \"model\": null, \"panels\": []}
 ],
 \"colours\": 3,
 \"layout\": {\"selected\": \"ada\", \"open\": true}}
")
    (pcase-let ((`(,crew . ,problems) (agent-workspace-crew-read project)))
      (should (equal (plist-get crew :agents)
                     '((:name "ada" :role "builder" :colour "blue") (:name "yan" :role "builder"))))
      (should (equal (plist-get crew :layout) '(:selected "ada" :open t)))
      (should (equal problems
                     (list "crew.json: unknown key \"colours\": ignored"
                           "crew.json: agent 2: not a name: \"Bad Name\": left out"
                           (concat "crew.json: agent 3 (ken): its colour \"gold\" isn't one of "
                                   (string-join agent-workspace-colours ", ") ": left out")
                           "crew.json: agent 4 (sam): its mode \"yolo\" isn't one of default, acceptEdits, plan, auto, dontAsk, bypassPermissions: left out"
                           "crew.json: agent 5 (ada): its name twice: left out"
                           "crew.json: agent 6 (tim): no role: left out"
                           "crew.json: agent 7: an agent is an object: {\"name\": ..., \"role\": ...}: left out"
                           "crew.json: agent 8 (vic): its asleep \"yes\" isn't true or false: left out"
                           (concat "crew.json: agent 9 (wes): its kind \"robot\" isn't one of "
                                   (mapconcat (lambda (kind) (symbol-name (car kind))) agent-workspace-kinds ", ")
                                   ": left out")
                           "crew.json: agent 10 (xan): its model 4 isn't a string: left out"))))))

(ert-deftest agent-workspace-saved/its-own-effort ()
  "An agent's own effort in crew.json, inherit over its role's too; its
role's isn't said, nor none. One that isn't a string: the agent left out."
  (let* ((role '(:name "builder" :effort "low"))
         (agent-workspace-role-function (lambda (_project _role) role))
         (saved (lambda (effort)
                  (plist-get (agent-workspace--crew-entry
                              (agent-workspace--make-agent :name "ada" :role "builder" :effort effort :project "/p/"))
                             :effort))))
    (should (equal (funcall saved "high") "high"))
    (should (equal (funcall saved "inherit") "inherit"))
    (should-not (funcall saved "low"))
    (should-not (funcall saved nil)))
  (agent-workspace-test-saved "own-effort"
    (agent-workspace-test-saved--write project "{\"version\": 2, \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"effort\": \"high\"},
  {\"name\": \"ken\", \"role\": \"builder\", \"effort\": 3}]}
")
    (pcase-let ((`(,crew . ,problems) (agent-workspace-crew-read project)))
      (should (equal (plist-get crew :agents) '((:name "ada" :role "builder" :effort "high"))))
      (should (equal problems '("crew.json: agent 2 (ken): its effort 3 isn't a string: left out"))))))

(ert-deftest agent-workspace-saved/a-worker-has-no-effort-of-its-own ()
  "A worker's effort in crew.json, written by hand: its role's as its crew
opens again, and gone from the file.  A fixed agent's stays."
  (agent-workspace-test-saved "worker-effort"
    (make-directory (expand-file-name ".agent-workspace/roles" project) t)
    (write-region "---\ndescription: checks\neffort: low\n---\nYou check.\n" nil
                  (expand-file-name ".agent-workspace/roles/critic.md" project) nil 'silent)
    (agent-workspace-test-saved--write project "{\"version\": 2, \"agents\": [
  {\"name\": \"bob\", \"worker\": true, \"role\": \"critic\", \"asleep\": true, \"effort\": \"high\"},
  {\"name\": \"ada\", \"role\": \"critic\", \"asleep\": true, \"effort\": \"high\"}]}
")
    (agent-workspace-open t)
    (let ((effort (lambda (name) (agent-workspace-effort-of (agent-workspace-agent name project)))))
      (should (equal (agent-workspace-agent-role (agent-workspace-agent "bob" project)) "critic"))
      (should (equal (funcall effort "bob") "low"))
      (should (equal (funcall effort "ada") "high")))
    (agent-workspace-crew-save project)
    (should (equal (mapcar (lambda (entry) (cons (plist-get entry :name) (plist-get entry :effort)))
                           (plist-get (car (agent-workspace-crew-read project)) :agents))
                   '(("ada" . "high") ("bob"))))))

(ert-deftest agent-workspace-saved/another-kind-s-mode-any-string ()
  "Another kind's agent's mode in crew.json: any string, one its kind's
:modes lack kept (its adapter's ids change: Codex's old auto); not a
string, left out."
  (agent-workspace-test-saved "kind-mode"
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"kind\": \"codex\", \"mode\": \"auto\"},
  {\"name\": \"ken\", \"role\": \"builder\", \"kind\": \"codex\", \"mode\": 3}
 ]}
")
    (pcase-let ((`(,crew . ,problems) (agent-workspace-crew-read project)))
      (should (equal (plist-get crew :agents) '((:name "ada" :role "builder" :mode "auto" :kind codex))))
      (should (equal problems '("crew.json: agent 2 (ken): its mode 3 isn't a string: left out"))))))

(ert-deftest agent-workspace-saved/a-wrong-entry-kept-as-it-was ()
  "An entry left out as wrong (ken's colour gold) stays in crew.json, as it
was, after the running crew's agents, through every write after; mended
and read again (gR), it's an agent of the crew (doom-pbk.61)."
  (agent-workspace-test-saved "kept-wrong"
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\"},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"gold\", \"model\": \"opus\", \"loop\": true}
 ],
 \"layout\": {\"view\": \"stage\", \"room\": \"bottom\", \"selected\": \"ada\", \"open\": true}}
")
    (let ((agent-workspace--crew-left-out (make-hash-table :test #'equal))
          (agent-workspace--crew-seen (make-hash-table :test #'equal))
          (agent-workspace--crew-stale-said (make-hash-table :test #'equal)))
      (agent-workspace-open t)
      (let ((ada (agent-workspace-agent "ada" project)))
        (should-not (agent-workspace-agent "ken" project))
        (agent-workspace-recolour ada "cyan")
        (agent-workspace-create :role "investigator" :name "sam")
        (let ((text (agent-workspace-test-saved--file project)))
          (should (string-search "{\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"cyan\"}" text))
          (should (string-search "{\"name\": \"sam\"" text))
          (should (string-search "  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"gold\", \"model\": \"opus\", \"loop\": true}\n ]"
                                 text)))
        ;; Mended by hand, read again: in the crew.
        (agent-workspace-test-saved--write project (replace-regexp-in-string "gold" "green" (agent-workspace-test-saved--file project)))
        (cl-letf (((symbol-function 'y-or-n-p) #'always)
                  ((symbol-function 'agent-workspace--dispatch-soon) #'ignore)
                  ((symbol-function 'agent-workspace--beads-watch-update) #'ignore))
          (with-current-buffer (agent-workspace--issues-buffer project)
            (agent-workspace-crew-reload)))
        (should (equal (agent-workspace-agent-colour (agent-workspace-agent "ken" project)) "green"))
        (should (= (with-temp-buffer (insert (agent-workspace-test-saved--file project))
                                     (count-matches "\"name\": \"ken\"" (point-min) (point-max)))
                   1))))))

(ert-deftest agent-workspace-saved/edited-by-hand-not-overwritten ()
  "crew.json edited by hand and not read again: the crew changing doesn't
overwrite it, said once (the room, a message): gR reads it; read, it's
written again as the crew changes (doom-pbk.61)."
  (agent-workspace-test-saved "by-hand"
    (let ((agent-workspace--crew-left-out (make-hash-table :test #'equal))
          (agent-workspace--crew-seen (make-hash-table :test #'equal))
          (agent-workspace--crew-stale-said (make-hash-table :test #'equal)))
      (agent-workspace-open t)
      (let ((ada (agent-workspace-create :role "builder" :name "ada")))
        (should (string-search "\"colour\": \"blue\"" (agent-workspace-test-saved--file project)))
        (let ((edited (replace-regexp-in-string "\"colour\": \"blue\"" "\"colour\": \"blue\", \"model\": \"haiku\""
                                                (agent-workspace-test-saved--file project))))
          (agent-workspace-test-saved--write project edited)
          ;; An event for an agent (it reads whom to: crew.json only
          ;; looked at) doesn't make it read (doom-pbk.166).
          (agent-workspace-inbox-add project "ada" "the build broke" :from "ci")
          (agent-workspace-recolour ada "cyan")
          (agent-workspace-recolour ada "red")
          (should (equal (agent-workspace-test-saved--file project) edited))
          (let ((said (with-current-buffer (agent-workspace--room-buffer project) (buffer-string))))
            (should (= (with-temp-buffer (insert said)
                                         (count-matches "crew.json was changed outside this Emacs: gR reads it"
                                                        (point-min) (point-max)))
                       1))))
        ;; gR: read; written again after.
        (with-current-buffer (agent-workspace--issues-buffer project)
          (agent-workspace-crew-reload))
        (should (equal (agent-workspace-agent-colour ada) "blue"))
        (agent-workspace-recolour ada "green")
        (should (string-search "\"colour\": \"green\"" (agent-workspace-test-saved--file project)))))))

(ert-deftest agent-workspace-saved/a-wrong-layout-said ()
  "A layout that isn't an object, or a value of it that's wrong: said,
ignored; the agents read."
  (agent-workspace-test-saved "wrong-layout"
    (agent-workspace-test-saved--write project "{\"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}], \"layout\": \"stage\"}\n")
    (should (equal (agent-workspace-crew-read project)
                   '((:agents ((:name "ada" :role "builder")) :layout nil)
                     "crew.json: its layout isn't an object: ignored")))
    (agent-workspace-test-saved--write project "{\"agents\": [], \"layout\": {\"talk\": 3, \"selected\": \"ada\", \"sources_off\": [[\"ci\"]], \"minimap\": false}}\n")
    (should (equal (agent-workspace-crew-read project)
                   '((:agents nil :layout (:selected "ada" :minimap nil))
                     "crew.json: its layout's talk 3 isn't a name: ignored"
                     "crew.json: its layout's sources_off [[\"ci\"]] isn't a list of [source, target]: ignored")))
    ;; In its settings: the same, an older file's in its layout, right, in
    ;; its place.
    (agent-workspace-test-saved--write project "{\"agents\": [], \"layout\": {\"talk\": \"ask\"}, \"settings\": {\"messages\": {\"talk\": null, \"sources_off\": \"ci\"}}}\n")
    (should (equal (agent-workspace-crew-read project)
                   '((:agents nil :layout nil :messages (:talk ask) :settings nil)
                     "crew.json: its settings' messages' talk null isn't a name: ignored"
                     "crew.json: its settings' messages' sources_off \"ci\" isn't a list of [source, target]: ignored")))))

;; ====== STARTED AGAIN ======

(ert-deftest agent-workspace-saved/its-role-s-kind ()
  "An agent runs its role's kind (kind:), else `agent-workspace-kind': that
one isn't written, and it comes back from its role; another is written."
  (agent-workspace-test-saved "role-kind"
    (let* ((agent-workspace-kinds (append agent-workspace-kinds '((robot :config ignore) (droid :config ignore))))
           (roles agent-workspace-role-function)
           (agent-workspace-role-function
            (lambda (project name)
              (let ((role (funcall roles project name)))
                (if (equal name "investigator") (plist-put (copy-sequence role) :kind 'robot) role)))))
      (let ((sam (agent-workspace-create :role "investigator" :name "sam"))
            (ada (agent-workspace-create :role "builder" :name "ada"))
            (ken (agent-workspace-create :role "builder" :name "ken" :kind 'droid)))
        (should (eq (agent-workspace-agent-kind sam) 'robot))
        (should (eq (agent-workspace-agent-kind ada) 'claude-code))
        (should (eq (agent-workspace-agent-kind ken) 'droid))
        (let ((text (agent-workspace-test-saved--compact (agent-workspace-crew-text project))))
          (should (string-search "{\"name\": \"sam\", \"role\": \"investigator\", \"colour\": \"magenta\"}" text))
          (should (string-search "\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\", \"kind\": \"droid\"" text))))
      (agent-workspace-crew-save project)
      (agent-workspace-close project)
      (agent-workspace-open t)
      (should (eq (agent-workspace-agent-kind (agent-workspace-agent "sam" project)) 'robot))
      (should (eq (agent-workspace-agent-kind (agent-workspace-agent "ada" project)) 'claude-code))
      (should (eq (agent-workspace-agent-kind (agent-workspace-agent "ken" project)) 'droid)))))

(ert-deftest agent-workspace-saved/its-given-kind ()
  "A kind given an agent is written though it's the one its role has now,
switched back to it with e, say: `agent-workspace-kind' another's after,
it comes back as it was, on its model; one given none is its role's."
  (agent-workspace-test-saved "given-kind"
    (let ((agent-workspace-kinds (append agent-workspace-kinds '((droid :config ignore)))))
      (let ((ada (agent-workspace-create :role "builder" :name "ada" :kind 'droid)))
        (agent-workspace-create :role "builder" :name "ken")
        (agent-workspace-set-kind ada 'claude-code "opus"))
      (agent-workspace-crew-save project)
      (should (equal (mapcar (lambda (entry) (plist-get entry :kind))
                             (plist-get (car (agent-workspace-crew-read project)) :agents))
                     '(claude-code nil)))
      (agent-workspace-close project)
      (let ((agent-workspace-kind 'droid))
        (agent-workspace-open t)
        (let ((ada (agent-workspace-agent "ada" project)))
          (should (equal (list (agent-workspace-agent-kind ada) (agent-workspace-agent-model ada))
                         '(claude-code "opus"))))
        (should (eq (agent-workspace-agent-kind (agent-workspace-agent "ken" project)) 'droid))))))

(ert-deftest agent-workspace-saved/started-again ()
  "SPC o w with no crew running: every agent in crew.json again, fresh, in its
worktree (reused), its colour, model, mode; asleep ones asleep (no session);
one whose role is gone stuck, saying why; the selected one's pane open."
  (agent-workspace-test-saved "again"
    (let ((ada (agent-workspace-create :role "builder" :name "ada")))
      (write-region "work\n" nil (expand-file-name "wip" (agent-workspace-agent-worktree ada))))
    (agent-workspace-close project)
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\"},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\", \"asleep\": true},
  {\"name\": \"sam\", \"role\": \"investigator\", \"colour\": \"magenta\", \"model\": \"opus\", \"mode\": \"plan\"},
  {\"name\": \"tim\", \"role\": \"wizard\", \"colour\": \"cyan\"}
 ],
 \"layout\": {\"view\": \"stage\", \"room\": \"bottom\", \"selected\": \"sam\", \"open\": true}}
")
    (setq started nil)
    (let ((app (agent-workspace-open t)))
      (should (equal (sort (copy-sequence started) #'string<) '("ada" "sam")))
      (let ((ada (agent-workspace-agent "ada" project))
            (ken (agent-workspace-agent "ken" project))
            (sam (agent-workspace-agent "sam" project))
            (tim (agent-workspace-agent "tim" project)))
        (should (eq (agent-workspace-agent-state ada) 'desk))
        (should (file-exists-p (expand-file-name "wip" (agent-workspace-agent-worktree ada))))
        (should (eq (agent-workspace-agent-state ken) 'asleep))
        (should-not (agent-workspace-agent-buffer ken))
        (should (file-directory-p (agent-workspace-agent-worktree ken)))
        (should (equal (list (agent-workspace-agent-colour sam) (agent-workspace-agent-model sam)
                             (agent-workspace-agent-mode sam))
                       '("magenta" "opus" "plan")))
        (should (eq (agent-workspace-agent-state tim) 'stuck))
        (should (equal (agent-workspace-agent-error tim) "its role wizard is gone"))
        (should (eq (agent-workspace--app-selected app) sam))
        (should (eq (agent-workspace--app-open app) sam))
        (should (get-buffer-window (agent-workspace-agent-buffer sam)))))
    ;; Started again: crew.json as it was (nothing written meanwhile).
    (should (string-search "{\"name\": \"tim\", \"role\": \"wizard\"" (agent-workspace-test-saved--file project)))))

(ert-deftest agent-workspace-saved/its-talk-switch-kept ()
  "A new crew's agents message each other freely (`agent-workspace-talk',
on), crew.json saying so; a crew whose crew.json says ask keeps asking,
started again (each agent's session started once the switch is set, the
whole crew there), until T changes it (doom-pbk.137, doom-pbk.147)."
  (should (eq (default-value 'agent-workspace-talk) 'on))
  (agent-workspace-test-saved "talk-new"
    (agent-workspace-create :role "builder" :name "ada")
    (should (eq (agent-workspace-talk-mode project) 'on))
    (should (string-search "\"talk\": \"on\"" (agent-workspace-test-saved--file project))))
  (agent-workspace-test-saved "talk-ask"
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\"},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\"}
 ],
 \"layout\": {\"view\": \"stage\", \"room\": \"bottom\", \"talk\": \"ask\"}}
")
    (let ((told nil)
          (start (symbol-function 'agent-workspace--start)))
      ;; Each started with the whole crew there, the switch as crew.json
      ;; says (doom-pbk.147: set after they'd all started).
      (cl-letf (((symbol-function 'agent-workspace--start)
                 (lambda (agent)
                   (push (list (agent-workspace-agent-name agent) (agent-workspace-talk-mode project)
                               (mapcar #'agent-workspace-agent-name (agent-workspace-agents project)))
                         told)
                   (funcall start agent))))
        (agent-workspace-open t))
      ;; Each as its worktree is there, in either order.
      (should (equal (sort told (lambda (a b) (string< (car a) (car b))))
                     '(("ada" ask ("ada" "ken")) ("ken" ask ("ada" "ken"))))))
    (should (agent-workspace-agent "ada" project))
    (should (eq (agent-workspace-talk-mode project) 'ask))
    (with-current-buffer (agent-workspace--issues-buffer project)
      (agent-workspace-talk-cycle))
    (should (eq (agent-workspace-talk-mode project) 'on))
    (agent-workspace-crew-save project)
    (should (string-search "\"talk\": \"on\"" (agent-workspace-test-saved--file project)))))

(ert-deftest agent-workspace-saved/an-agent-made-while-it-doesn-t-run ()
  "An agent made with no crew running (M-x, cmd, Lisp: no app open):
crew.json keeps its saved agents and its layout as they were, beside it; a
write after (it's recoloured) too. The app opened: they start beside it,
asleep ones asleep, its layout applied; crew.json then as the app has it
\(doom-pbk.56)."
  (agent-workspace-test-saved "made-meanwhile"
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\", \"loop\": true, \"panels\": [\"logs\", \"tests\"]},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\", \"model\": \"opus\", \"asleep\": true},
  {\"name\": \"tim\", \"role\": \"builder\", \"colour\": \"cyan\"}
 ],
 \"layout\": {\"view\": \"stage\", \"room\": \"open\", \"selected\": \"ken\", \"open\": false, \"minimap\": false, \"talk\": \"on\", \"sources_off\": [[\"ci\", \"#reviewer\"]]}}
")
    (let ((sam (agent-workspace-create :role "investigator" :name "sam")))
      (should (equal started '("sam")))
      (should (equal (agent-workspace-test-saved--file project) "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\", \"loop\": true, \"panels\": [\"logs\", \"tests\"]},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\", \"model\": \"opus\", \"asleep\": true},
  {\"name\": \"tim\", \"role\": \"builder\", \"colour\": \"cyan\"},
  {\"name\": \"sam\", \"role\": \"investigator\", \"colour\": \"magenta\"}
 ],
 \"layout\": {\"view\": \"stage\", \"activity\": \"folded\", \"selected\": \"ken\", \"open\": false, \"minimap\": false},
 \"settings\": {\"messages\": {\"talk\": \"on\", \"sources_off\": [[\"ci\", \"#reviewer\"]]}}}
"))
      (agent-workspace-recolour sam "yellow")
      (should (string-search "{\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\", \"model\": \"opus\", \"asleep\": true}"
                             (agent-workspace-test-saved--file project)))
      (should (string-search "{\"name\": \"sam\", \"role\": \"investigator\", \"colour\": \"yellow\"}"
                             (agent-workspace-test-saved--file project))))
    ;; The app opened: the saved ones start beside sam.
    (setq started nil)
    (cl-letf (((symbol-function 'agent-workspace--dispatch-soon) #'ignore)
              ((symbol-function 'agent-workspace--beads-watch-update) #'ignore))
      (let ((app (agent-workspace-open t)))
        (should (equal started '("tim")))
        (should (equal (mapcar #'agent-workspace-agent-name (agent-workspace-agents project))
                       '("sam" "ada" "ken" "tim")))
        (let ((ada (agent-workspace-agent "ada" project))
              (ken (agent-workspace-agent "ken" project)))
          (should (eq (agent-workspace-agent-state ada) 'asleep))
          (should (agent-workspace-agent-loop ada))
          (should (equal (gethash ada agent-workspace--crew-panels) '("logs" "tests")))
          (should (eq (agent-workspace-agent-state ken) 'asleep))
          (should (equal (agent-workspace-agent-model ken) "opus"))
          (should (eq (agent-workspace--app-selected app) ken)))
        (should (eq (agent-workspace--talk-switch project) 'on))
        (should (equal (agent-workspace-inbox-sources-off project) '(("ci" . "#reviewer"))))
        (should-not (gethash (agent-workspace--root project) agent-workspace--crew-kept))
        (agent-workspace-crew-save project)
        (let ((text (agent-workspace-test-saved--file project)))
          (dolist (name '("ada" "ken" "sam" "tim"))
            (should (string-search (format "{\"name\": \"%s\"" name) text)))
          (should (string-search "\"selected\": \"ken\", \"open\": false" text)))))))

(ert-deftest agent-workspace-saved/its-worktrees-made-one-after-another ()
  "A crew whose worktrees are gone, started again: each made, then each
removed, by a git that refuses a second `worktree' command while one runs, as
git can fail on what another has half written."
  (agent-workspace-test-saved "one-after-another"
    (agent-workspace-test-saved--write project "{\"version\": 2, \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\"},
  {\"name\": \"ken\", \"role\": \"builder\"},
  {\"name\": \"tim\", \"role\": \"builder\"}
 ]}
")
    (let* ((bin (make-temp-file (agent-workspace-test-tmp-file "one-git-") t))
           (refused (expand-file-name "refused" bin))
           (git (expand-file-name "git" bin))
           (failed nil))
      (write-region (format "#!/bin/sh
[ \"$1\" = worktree ] || exec '%1$s' \"$@\"
mkdir '%2$s/busy' 2>/dev/null || { echo \"$*\" >>'%3$s'; echo 'two at once' >&2; exit 1; }
'%1$s' \"$@\"; status=$?
sleep 0.1; rmdir '%2$s/busy'; exit $status
" (executable-find "git") bin refused)
                    nil git nil 'silent)
      (set-file-modes git #o755)
      (let ((exec-path (cons bin exec-path)))
        (agent-workspace-open t)
        (should-not (file-exists-p refused))
        (should (equal (sort (copy-sequence started) #'string<) '("ada" "ken" "tim")))
        (dolist (agent (agent-workspace-agents project))
          (agent-workspace-forget agent 'remove (lambda (_agent why _stay) (when why (push why failed)))))
        (agent-workspace-test-settled)
        (should-not failed)
        (should-not (file-exists-p refused))
        (should-not (file-expand-wildcards (expand-file-name ".agent-shell/worktrees/*" project)))))))

(ert-deftest agent-workspace-saved/a-crew-picked-while-it-doesn-t-run ()
  "A crew picked with no crew running (M-x, cmd: no app open): the agents
crew.json keeps are the crew's, counted as its running ones are, their names
and initials not given again (doom-pbk.128). Every agent of full kept:
nothing to add, one from before workers that looped counted as one (its row in c's menu says so), nothing made, crew.json only
looked at. A scribe and a worker kept: a worker made; the app opened,
the three run, none asleep for its role's max."
  (agent-workspace-test-saved "crew-meanwhile"
    (let ((full "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"scribe\"},
  {\"name\": \"grace\", \"worker\": true},
  {\"name\": \"linus\", \"role\": \"reviewer\", \"loop\": true}
 ]}
"))
      (agent-workspace-test-saved--write project full)
      (should (equal (agent-workspace-crew-members project)
                     '(("ada" . "scribe") ("grace") ("linus"))))
      (should-not (agent-workspace-crew-missing
                   project (alist-get "full" (agent-workspace-crew-specs project) nil nil #'equal)))
      (should-not (plist-get (alist-get "full" (agent-workspace--crew-facts project) nil nil #'equal) :missing))
      (should (equal (agent-workspace-crew-make project "full") '(nil nil nil)))
      (should-not (agent-workspace-agents project))
      (should-not started)
      (should (equal (with-temp-buffer (insert-file-contents (agent-workspace-test-saved--path project)) (buffer-string)) full))
      ;; Only looked at: one edited by hand meanwhile isn't taken as read.
      (should-not (gethash (agent-workspace--root project) agent-workspace--crew-seen)))
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"scribe\"},
  {\"name\": \"grace\", \"worker\": true}
 ]}
")
    (should (equal (agent-workspace-crew-agents-text
                    (plist-get (alist-get "full" (agent-workspace--crew-facts project) nil nil #'equal) :missing))
                   "worker"))
    (pcase-let ((`(,made ,failed ,text) (agent-workspace-crew-make project "full")))
      (should (equal (mapcar #'agent-workspace-agent-name made) '("linus")))
      (should-not failed)
      (should (equal text "crew full: + worker linus")))
    (should (equal (reverse started) '("linus")))
    (let ((text (agent-workspace-test-saved--file project)))
      (dolist (name '("ada" "grace" "linus"))
        (should (string-search (format "{\"name\": \"%s\"" name) text))))
    ;; The app opened: the kept ones start beside them, none over its max.
    (setq started nil)
    (cl-letf (((symbol-function 'agent-workspace--dispatch-soon) #'ignore)
              ((symbol-function 'agent-workspace--beads-watch-update) #'ignore))
      (agent-workspace-open t)
      (should (equal (sort started #'string<) '("ada" "grace")))
      (should (equal (sort (mapcar #'agent-workspace-agent-name (agent-workspace-agents project)) #'string<)
                     '("ada" "grace" "linus")))
      (should-not (seq-some (lambda (agent) (eq (agent-workspace-agent-state agent) 'asleep))
                            (agent-workspace-agents project)))
      (should (equal (agent-workspace-crew-make project "full") '(nil nil nil))))))

(defun agent-workspace-test-saved--request (op payload)
  "OP's reply (parsed) as bin/agent-workspace gets it from
`default-directory': a request folder with PAYLOAD (JSON text)."
  (let ((dir (make-temp-file (agent-workspace-test-tmp-file "aws2-request-") t)))
    (with-temp-file (expand-file-name "request" dir) (insert op "\n" default-directory "\n"))
    (with-temp-file (expand-file-name "payload" dir) (insert payload))
    (json-parse-string (agent-workspace-test-answer dir)
                       :object-type 'plist :false-object nil :null-object nil)))

(ert-deftest agent-workspace-saved/a-saved-agent-s-name-and-colour ()
  "An agent crew.json keeps, not running, still has its name and colour
\(doom-pbk.138): a new agent named as it is refused, as for one running (c's
name prompt asks again, cmd new and a rename are refused), and crew.json
keeps it; a new agent's colour is none of theirs while one is free."
  (agent-workspace-test-saved "saved-names"
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"scribe\", \"colour\": \"blue\"},
  {\"name\": \"grace\", \"role\": \"builder\", \"colour\": \"magenta\"}
 ]}
")
    (let ((said nil))
      ;; c, builder, ada: refused, asked again; tim made.
      (cl-letf* ((answers '("builder" "ada" "tim"))
                 (answer (lambda (&rest _) (or (pop answers) (error "Asked more"))))
                 ((symbol-function 'completing-read) answer)
                 ((symbol-function 'read-string) answer)
                 ((symbol-function 'sit-for) #'ignore)
                 ((symbol-function 'message)
                  (lambda (format &rest args) (when format (push (apply #'format format args) said)))))
        ;; Not running: crew.json read.
        (should (string-match-p "\\`There.s an agent named ada already\\'"
                                (plist-get (agent-workspace-test-saved--request "new" "{\"role\":\"builder\",\"name\":\"ada\"}")
                                           :error)))
        (should (equal (agent-workspace-free-colour project "blue") "green"))
        (let ((tim (agent-workspace-new)))
          (should (seq-find (lambda (text) (string-match-p "\\`There.s an agent named ada already\\'" text)) said))
          (should (equal (agent-workspace-agent-name tim) "tim"))
          ;; The builder's blue is ada's, magenta grace's.
          (should (equal (agent-workspace-agent-colour tim) "green"))
          (should (equal (agent-workspace-agents project) (list tim)))
          ;; Running beside the kept crew: its names still taken.
          (should (string-match-p "\\`There.s an agent named grace already\\'"
                                  (plist-get (agent-workspace-test-saved--request "new" "{\"role\":\"reviewer\",\"name\":\"grace\"}")
                                             :error)))
          (dolist (name '("ada" "grace"))
            (should (string-match-p (format "\\`There.s an agent named %s already\\'" name)
                                    (cadr (should-error (agent-workspace-rename tim name) :type 'user-error)))))
          (should (equal (agent-workspace-free-colour project "blue") "yellow"))
          (should (equal (agent-workspace-agents project) (list tim))))))
    (let ((text (agent-workspace-test-saved--file project)))
      (should (string-search "{\"name\": \"ada\", \"role\": \"scribe\", \"colour\": \"blue\"}" text))
      (should (string-search "{\"name\": \"grace\", \"role\": \"builder\", \"colour\": \"magenta\"}" text))
      (should (string-search "{\"name\": \"tim\", \"role\": \"builder\", \"colour\": \"green\"}" text)))))

(ert-deftest agent-workspace-saved/no-more-than-its-role-allows ()
  "Five builders in crew.json, the project's builder with a max of 4: four
start, the fifth stays asleep, said; r on it is refused as s is, until one
stops (doom-pbk.41)."
  (agent-workspace-test-saved "max"
    (make-directory (expand-file-name ".agent-workspace/roles/" project) t)
    (write-region "---\ndescription: builds\nlabels: build\nmax: 4\n---\nBuild.\n" nil
                  (expand-file-name ".agent-workspace/roles/builder.md" project))
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\"},
  {\"name\": \"ben\", \"role\": \"builder\"},
  {\"name\": \"cal\", \"role\": \"builder\"},
  {\"name\": \"dan\", \"role\": \"builder\"},
  {\"name\": \"eve\", \"role\": \"builder\"}
 ]}
")
    (setq started nil)
    (agent-workspace-open t)
    (should (equal (sort (copy-sequence started) #'string<) '("ada" "ben" "cal" "dan")))
    (let ((eve (agent-workspace-agent "eve" project)))
      (should (eq (agent-workspace-agent-state eve) 'asleep))
      (should (string-search "eve (builder)        stays asleep: 4 builders run already, as many as the role allows"
                             (with-current-buffer (agent-workspace--room-buffer project) (buffer-string))))
      (should (equal (cadr (should-error (agent-workspace-restart eve) :type 'user-error))
                     "4 builders run already, as many as the role allows"))
      (should-error (agent-workspace-wake eve) :type 'user-error)
      (agent-workspace-sleep (agent-workspace-agent "ada" project))
      (agent-workspace-restart eve)
      (should (eq (agent-workspace-agent-state eve) 'desk)))))

(ert-deftest agent-workspace-saved/one-emacs-a-crew ()
  "The crew's lock naming another Emacs, alive: SPC o w and an agent made
are refused, saying where it runs. That Emacs gone: its lock taken over,
the crew starts here, the lock this Emacs's; closed, the lock goes
\(doom-pbk.66)."
  (agent-workspace-test-saved "lock"
    (let* ((lock (expand-file-name ".agent-shell/agent-workspace/crew.lock" project))
           (other (make-process :name "other-emacs" :noquery t :connection-type 'pipe
                                :command (list (expand-file-name invocation-name invocation-directory)
                                               "--batch" "-Q" (concat "--init-directory=" (agent-workspace-test-tmp-file "other-emacs/"))
                                               "--eval" "(sleep-for 60)"))))
      (unwind-protect
          (progn
            (make-directory (file-name-directory lock) t)
            (write-region (format "%d somewhere\n" (process-id other)) nil lock)
            (should (string-match-p "\\`The crew of lock runs in another Emacs (pid [0-9]+): open it there\\'"
                                    (cadr (should-error (agent-workspace-open t) :type 'user-error))))
            (should-not (agent-workspace--app project))
            (should-error (agent-workspace-create :role "builder" :name "ada") :type 'user-error)
            (should-not (agent-workspace-agents project)))
        (delete-process other))
      ;; `delete-process' only sends its kill: the process may still run a
      ;; moment after (on Linux CI the lock was refused once more).
      (should (agent-workspace-test-wait-for (lambda () (not (agent-workspace--crew-lock-holder project))) 5))
      ;; Gone: taken over.
      (agent-workspace-open t)
      (agent-workspace-create :role "builder" :name "ada")
      (should (string-prefix-p (format "%d " (emacs-pid))
                               (with-temp-buffer (insert-file-contents lock) (buffer-string))))
      (agent-workspace-close project)
      (should-not (file-exists-p lock)))))

(ert-deftest agent-workspace-saved/closed-and-opened-again ()
  "Q, then SPC o w: the same agents (names, roles, colours, models, modes),
fresh, waiting; the asleep one asleep; the same agent selected."
  (agent-workspace-test-saved "cycle"
    (agent-workspace-open t)
    (agent-workspace-create :role "builder" :name "ada" :colour "yellow")
    (agent-workspace-create :role "investigator" :name "sam" :model "haiku")
    (let ((ken (agent-workspace-create :role "builder" :name "ken")))
      (agent-workspace-sleep ken))
    (agent-workspace-select (agent-workspace-agent "sam" project))
    (with-current-buffer (agent-workspace--issues-buffer project)
      (agent-workspace-quit))
    (should-not (agent-workspace-agents project))
    (setq started nil)
    (let ((app (agent-workspace-open t)))
      (should (equal (mapcar (lambda (agent)
                               (list (agent-workspace-agent-name agent) (agent-workspace-agent-role agent)
                                     (agent-workspace-agent-colour agent) (agent-workspace-agent-model agent)
                                     (agent-workspace-agent-state agent)))
                             (agent-workspace--ordered project))
                     '(("ada" "builder" "yellow" nil desk) ("ken" "builder" "blue" nil asleep)
                       ("sam" "investigator" "magenta" "haiku" desk))))
      (should (equal (sort (copy-sequence started) #'string<) '("ada" "sam")))
      (should (equal (agent-workspace-agent-name (agent-workspace--app-selected app)) "sam")))))

(ert-deftest agent-workspace-saved/read-again ()
  "gR: an agent added to crew.json started, one taken out forgotten, each
asked first; a colour changed applied."
  (agent-workspace-test-saved "reload"
    (agent-workspace-open t)
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-create :role "builder" :name "ken")
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"red\"},
  {\"name\": \"sam\", \"role\": \"scribe\", \"colour\": \"cyan\"}
 ],
 \"layout\": {\"view\": \"stage\", \"room\": \"bottom\", \"selected\": \"ada\", \"open\": true}}
")
    (let ((asked nil))
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (prompt) (push prompt asked) t)))
        (with-current-buffer (agent-workspace--issues-buffer project)
          (agent-workspace-crew-reload)))
      (should (equal (reverse asked) '("Start sam (scribe), new in crew.json? "
                                       "Forget ken, gone from crew.json (its worktree kept)? "))))
    (should (equal (mapcar #'agent-workspace-agent-name (agent-workspace--ordered project)) '("ada" "sam")))
    (should (equal (agent-workspace-agent-colour (agent-workspace-agent "ada" project)) "red"))
    (agent-workspace-test-settled)
    (should (eq (agent-workspace-agent-state (agent-workspace-agent "sam" project)) 'desk))))

(ert-deftest agent-workspace-saved/its-loops-read-again ()
  "gR: a loop crew.json turns on asked first (it starts work); one it turns
off, applied."
  (skip-unless (executable-find "bd"))
  (agent-workspace-test-saved "reload-loops"
    (make-directory (expand-file-name ".beads" project))
    ;; Its looks and its watch on .beads not here: file-notify's events, read
    ;; by a later test's `read-event', made a question there (a panel's
    ;; trust) ask forever.
    (cl-letf (((symbol-function 'agent-workspace--dispatch-soon) #'ignore)
              ((symbol-function 'agent-workspace--beads-watch-update) #'ignore))
      (agent-workspace-open t)
      (let ((ada (agent-workspace-create :worker t :name "ada"))
            (ken (agent-workspace-create :worker t :name "ken")))
        (agent-workspace-loop-set ken t)
        (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"worker\": true, \"colour\": \"blue\", \"loop\": true},
  {\"name\": \"ken\", \"worker\": true, \"colour\": \"green\"}
 ],
 \"layout\": {\"view\": \"stage\", \"room\": \"bottom\", \"selected\": \"ada\", \"open\": true}}
")
        (let ((asked nil))
          (cl-letf (((symbol-function 'y-or-n-p) (lambda (prompt) (push prompt asked) t)))
            (with-current-buffer (agent-workspace--issues-buffer project)
              (agent-workspace-crew-reload)))
          (should (equal asked '("Turn ada's loop on, as crew.json says? "))))
        (should (agent-workspace-agent-loop ada))
        (should-not (agent-workspace-agent-loop ken))))))

;; ====== AN AGENT'S PANELS ======

(defconst agent-workspace-test-saved--panel
  ";;; panel.el --- Agent UI panel -*- lexical-binding: t; -*-
(agent-ui-dashboard
 :version 1
 :ui (:type \"text\" :id \"t\" :text \"\")
 :every 60
 :fetch (lambda (panel) (agent-ui-dashboard-update panel \"t\" :text default-directory)))
"
  "A panel showing where it runs.")

(defmacro agent-workspace-test-aws2-panels (name &rest body)
  "BODY as `agent-workspace-test-saved' runs it, its project with two
panels committed, logs and tests, and trusted (the trust file the test's
own); the panels open closed after."
  (declare (indent 1))
  `(let ((agent-ui-trust-file (agent-workspace-test-tmp-file (format "aws2-trust-%s.eld" ,name))))
     (unwind-protect
         (agent-workspace-test-saved ,name
           (let ((default-directory project))
             (make-directory ".agent-ui/dashboards" t)
             (dolist (panel '("logs" "tests"))
               (write-region agent-workspace-test-saved--panel nil (format ".agent-ui/dashboards/%s.el" panel)))
             (call-process "git" nil nil nil "add" ".agent-ui")
             (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "panels"))
           (agent-ui-trust-project project)
           ,@body)
       (dolist (buffer (buffer-list))
         (when (buffer-local-value 'agent-ui-dashboards--state buffer)
           (let ((kill-buffer-query-functions nil))
             (kill-buffer buffer)))))))

(defun agent-workspace-test-saved--open-panel (agent name)
  "Panel NAME opened as AGENT's session opens one (agent-ui open NAME)."
  (agent-ui-open-dashboard name (agent-workspace-agent-worktree agent) t))

(defun agent-workspace-test-saved--open-panels ()
  "The panels open: their canvases' names."
  (sort (mapcar #'buffer-name
                (seq-filter (lambda (buffer) (buffer-local-value 'agent-ui-dashboards--state buffer))
                            (buffer-list)))
        #'string<))

(defun agent-workspace-test-saved--own (agent)
  "A dashboard AGENT's branch alone has, try: its worktree's
.agent-ui/dashboards/try.el, not the main checkout's."
  (let ((own (expand-file-name ".agent-ui/dashboards/try.el" (agent-workspace-agent-worktree agent))))
    (make-directory (file-name-directory own) t)
    (write-region agent-workspace-test-saved--panel nil own)))

(defun agent-workspace-test-saved--draft (agent)
  "A dashboard's file elsewhere in AGENT's worktree: drafts/try.el."
  (let ((draft (expand-file-name "drafts/try.el" (agent-workspace-agent-worktree agent))))
    (make-directory (file-name-directory draft) t)
    (write-region agent-workspace-test-saved--panel nil draft)))

(ert-deftest agent-workspace-saved/panels-kept-across-a-rename ()
  "An agent renamed (its worktree moved): its panels open again in its new
worktree, named after it, one its branch alone has too; crew.json keeps
them (doom-ukm.6)."
  (agent-workspace-test-aws2-panels "panels-renamed"
    (let ((ada (agent-workspace-create :role "builder" :name "ada")))
      (agent-workspace-test-saved--own ada)
      (agent-workspace-test-saved--open-panel ada "tests")
      (agent-workspace-test-saved--open-panel ada "try")
      (agent-workspace-rename ada "grace")
      (agent-workspace-test-sleep 0.1)
      (should (equal (agent-workspace-test-saved--open-panels) '("Agent UI: tests · grace" "Agent UI: try · grace")))
      (dolist (canvas (agent-workspace-agent-panels ada))
        (should (equal (file-name-as-directory
                        (file-truename (agent-ui-dashboards--root (buffer-local-value 'agent-ui-dashboards--state canvas))))
                       (file-name-as-directory (file-truename (agent-workspace-agent-worktree ada))))))
      (should (string-search "{\"name\": \"grace\", \"role\": \"builder\", \"colour\": \"blue\", \"panels\": [\"tests\", \"try\"]}"
                             (agent-workspace-test-saved--file project))))))

(ert-deftest agent-workspace-saved/an-agents-panels-written ()
  "An agent's open panels in its entry, by name, sorted: written as one opens
or closes; none, no panels (put to sleep, they close: gone from it). One
its branch alone has: by its name too. Yours, from the main checkout: in
no agent's."
  (agent-workspace-test-aws2-panels "panels-written"
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (ken (agent-workspace-create :role "builder" :name "ken")))
      (agent-workspace-test-saved--open-panel ada "tests")
      (should (string-search "{\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\", \"panels\": [\"tests\"]}"
                             (agent-workspace-test-saved--file project)))
      (let ((logs (agent-workspace-test-saved--open-panel ada "logs")))
        (agent-workspace-test-saved--open-panel ken "tests")
        (agent-ui-open-dashboard "tests" project)
        (should (string-search "\"colour\": \"blue\", \"panels\": [\"logs\", \"tests\"]}" (agent-workspace-test-saved--file project)))
        (should (string-search "{\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"magenta\", \"panels\": [\"tests\"]}"
                               (agent-workspace-test-saved--file project)))
        (kill-buffer logs)
        (agent-workspace-test-sleep 0.1)
        (should (string-search "\"colour\": \"blue\", \"panels\": [\"tests\"]}" (agent-workspace-test-saved--file project))))
      (agent-workspace-test-saved--own ada)
      (agent-workspace-test-saved--open-panel ada "try")
      (should (equal (agent-workspace-agent-panel-names ada) '("tests" "try")))
      (should (string-search "\"panels\": [\"tests\", \"try\"]}" (agent-workspace-test-saved--file project)))
      (agent-workspace-sleep ken)
      (agent-workspace-test-sleep 0.1)
      (should (string-search "{\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"magenta\", \"asleep\": true}"
                             (agent-workspace-test-saved--file project))))))

(ert-deftest agent-workspace-saved/closing-keeps-the-panels ()
  "The crew closed: its agents' panels close with them, crew.json keeps them
\(Q; agent-workspace-close with its app open); a write still to come, with
them, done first."
  (agent-workspace-test-aws2-panels "panels-closing"
    (agent-workspace-open t)
    (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
           (tests (agent-workspace-test-saved--open-panel ada "tests"))
           (text (agent-workspace-test-saved--file project)))
      (should (string-search "\"panels\": [\"tests\"]" text))
      (with-current-buffer (agent-workspace--issues-buffer project)
        (agent-workspace-quit))
      (should-not (buffer-live-p tests))
      (agent-workspace-test-sleep 0.2)
      (should (equal (agent-workspace-test-saved--file project) text))))
  (agent-workspace-test-aws2-panels "panels-closing-app-open"
    (agent-workspace-open t)
    (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
           (tests (agent-workspace-test-saved--open-panel ada "tests"))
           (text (agent-workspace-test-saved--file project)))
      (agent-workspace-close project)
      (should-not (buffer-live-p tests))
      (agent-workspace-test-sleep 0.2)
      (should (equal (agent-workspace-test-saved--file project) text))))
  ;; One closed as the crew closes (its change said after): nothing written
  ;; after, its crew gone.
  (agent-workspace-test-aws2-panels "panels-closing-at-once"
    (agent-workspace-open t)
    (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
           (logs (agent-workspace-test-saved--open-panel ada "logs"))
           (text (progn (agent-workspace-test-saved--open-panel ada "tests") (agent-workspace-test-saved--file project))))
      (kill-buffer logs)
      (agent-workspace-close project)
      (agent-workspace-test-sleep 0.2)
      (should (equal (agent-workspace-test-saved--file project) text))))
  ;; Debounced for real: the write closing does has them.
  (agent-workspace-test-aws2-panels "panels-flushed"
    (cl-letf* ((run-at-time (symbol-function 'run-at-time))
               ((symbol-function 'run-at-time)
                (lambda (time repeat fn &rest args)
                  (if (eq fn #'agent-workspace-crew-save)
                      (funcall run-at-time 3600 nil #'ignore)
                    (apply run-at-time time repeat fn args)))))
      (let ((ada (agent-workspace-create :role "builder" :name "ada")))
        (agent-workspace-test-saved--open-panel ada "tests")
        (should-not (agent-workspace-test-saved--file project))
        (agent-workspace-close project)
        (agent-workspace-test-sleep 0.2)
        (should (string-search "{\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\", \"panels\": [\"tests\"]}"
                               (agent-workspace-test-saved--file project)))))))

(ert-deftest agent-workspace-saved/wrong-panels-left-out ()
  "An entry whose panels aren't a list of names is left out, said by its
place and name."
  (agent-workspace-test-saved "wrong-panels"
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"panels\": [\"tests\"]},
  {\"name\": \"ken\", \"role\": \"builder\", \"panels\": \"tests\"},
  {\"name\": \"sam\", \"role\": \"builder\", \"panels\": [\"tests\", 3]},
  {\"name\": \"tim\", \"role\": \"builder\", \"panels\": {\"tests\": \"logs\"}},
  {\"name\": \"una\", \"role\": \"builder\", \"panels\": [\"\"]}
 ],
 \"layout\": null}
")
    (pcase-let ((`(,crew . ,problems) (agent-workspace-crew-read project)))
      (should (equal (plist-get crew :agents) '((:name "ada" :role "builder" :panels ("tests")))))
      (should (equal problems
                     '("crew.json: agent 2 (ken): its panels \"tests\" aren't a list of names: left out"
                       "crew.json: agent 3 (sam): its panels [\"tests\", 3] aren't a list of names: left out"
                       "crew.json: agent 4 (tim): its panels {\"tests\": \"logs\"} aren't a list of names: left out"
                       "crew.json: agent 5 (una): its panels [\"\"] aren't a list of names: left out"))))))

(ert-deftest agent-workspace-saved/panels-opened-again ()
  "Started again from crew.json: each agent that starts opens its panels again,
in its worktree (its own, shown only as its pane's tabs: one at a time); an
asleep one, none; one whose file is gone skipped, said, the others open.
Nothing written meanwhile."
  (agent-workspace-test-aws2-panels "panels-again"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-create :role "builder" :name "ken")
    (agent-workspace-close project)
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\", \"panels\": [\"gone\", \"logs\", \"tests\"]},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\", \"asleep\": true, \"panels\": [\"tests\"]}
 ],
 \"layout\": {\"view\": \"stage\", \"room\": \"bottom\", \"selected\": \"ada\", \"open\": true}}
")
    (let ((warned nil))
      (cl-letf (((symbol-function 'display-warning) (lambda (_type message &rest _) (push message warned))))
        (agent-workspace-open t))
      (let ((ada (agent-workspace-agent "ada" project)))
        (should (equal (agent-workspace-test-saved--open-panels) '("Agent UI: logs · ada" "Agent UI: tests · ada")))
        (dolist (canvas (agent-workspace-agent-panels ada))
          (should (equal (file-truename (agent-ui-dashboards--root (buffer-local-value 'agent-ui-dashboards--state canvas)))
                         (file-truename (agent-workspace-agent-worktree ada))))
          ;; Shown in ada's Agent UI, as its views.
          (dolist (window (get-buffer-window-list canvas nil t))
            (should (eq (agent-workspace--window-agent window) ada)))))
      (should (equal warned '("ada's panel gone: not one of this project's: logs, tests: skipped"))))
    (should (string-search "\"panels\": [\"gone\", \"logs\", \"tests\"]" (agent-workspace-test-saved--file project)))))

(ert-deftest agent-workspace-saved/an-asleep-agents-panels-when-it-wakes ()
  "Started again asleep: its panels kept in crew.json (written meanwhile), none
open; woken, they open (doom-ukm.7)."
  (agent-workspace-test-aws2-panels "asleep-panels"
    (agent-workspace-create :role "builder" :name "ken")
    (agent-workspace-close project)
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\", \"asleep\": true, \"panels\": [\"logs\", \"tests\"]}
 ],
 \"layout\": {\"view\": \"stage\", \"room\": \"bottom\", \"selected\": \"ken\", \"open\": true}}
")
    (agent-workspace-open t)
    (let ((ken (agent-workspace-agent "ken" project)))
      (should (eq (agent-workspace-agent-state ken) 'asleep))
      (should-not (agent-workspace-test-saved--open-panels))
      (agent-workspace-recolour ken "blue")
      (should (string-search "{\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"blue\", \"asleep\": true, \"panels\": [\"logs\", \"tests\"]}"
                             (agent-workspace-test-saved--file project)))
      (agent-workspace-wake ken)
      (should (equal (agent-workspace-test-saved--open-panels) '("Agent UI: logs · ken" "Agent UI: tests · ken")))
      (agent-workspace-test-sleep 0.1)
      (should (string-search "{\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"blue\", \"panels\": [\"logs\", \"tests\"]}"
                             (agent-workspace-test-saved--file project))))))

(ert-deftest agent-workspace-saved/read-again-applies-panels ()
  "gR after crew.json's panels edited: a running agent's opened and closed as
listed; an asleep one's kept for when it wakes (doom-ukm.7)."
  (agent-workspace-test-aws2-panels "reload-panels"
    (agent-workspace-open t)
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (ken (agent-workspace-create :role "builder" :name "ken")))
      (agent-workspace-test-saved--open-panel ada "tests")
      (agent-workspace-sleep ken)
      (agent-workspace-test-sleep 0.1)
      (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\", \"panels\": [\"logs\"]},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"magenta\", \"asleep\": true, \"panels\": [\"tests\"]}
 ],
 \"layout\": {\"view\": \"stage\", \"room\": \"bottom\", \"selected\": \"ada\", \"open\": true}}
")
      (with-current-buffer (agent-workspace--issues-buffer project)
        (agent-workspace-crew-reload))
      (agent-workspace-test-sleep 0.1)
      (should (equal (agent-workspace-test-saved--open-panels) '("Agent UI: logs · ada")))
      (agent-workspace-wake ken)
      (should (equal (agent-workspace-test-saved--open-panels) '("Agent UI: logs · ada" "Agent UI: tests · ken"))))))

(ert-deftest agent-workspace-saved/a-file-from-elsewhere-no-panel ()
  "A dashboard's file elsewhere in its worktree (an older crew.json's):
Agent UI opens none, so it's skipped, said, the others open."
  (agent-workspace-test-aws2-panels "panels-elsewhere"
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (warned nil))
      (agent-workspace-test-saved--draft ada)
      (cl-letf (((symbol-function 'display-warning) (lambda (_type message &rest _) (push message warned))))
        (agent-workspace-open-panels ada '("drafts/try.el" "tests")))
      (should (equal warned '("ada's panel drafts/try.el: not one of this project's (in .agent-ui/dashboards/): give its name: skipped")))
      (should (equal (agent-workspace-agent-panel-names ada) '("tests"))))))

(ert-deftest agent-workspace-saved/panels-closed-and-opened-again ()
  "Q, then SPC o w: each agent's panels open again with it, in its worktree
\(one its branch alone has too); the one put to sleep closed its own: none."
  (agent-workspace-test-aws2-panels "panels-cycle"
    (agent-workspace-open t)
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (ken (agent-workspace-create :role "builder" :name "ken"))
          (sam (agent-workspace-create :role "builder" :name "sam")))
      (agent-workspace-test-saved--own ada)
      (agent-workspace-test-saved--open-panel ada "tests")
      (agent-workspace-test-saved--open-panel ada "logs")
      (agent-workspace-test-saved--open-panel ada "try")
      (agent-workspace-test-saved--open-panel ken "tests")
      (agent-workspace-test-saved--open-panel sam "logs")
      (agent-workspace-sleep sam)
      (agent-workspace-test-sleep 0.1))
    (with-current-buffer (agent-workspace--issues-buffer project)
      (agent-workspace-quit))
    (should-not (agent-workspace-test-saved--open-panels))
    (agent-workspace-open t)
    (should (equal (agent-workspace-test-saved--open-panels)
                   '("Agent UI: logs · ada" "Agent UI: tests · ada" "Agent UI: tests · ken" "Agent UI: try · ada")))
    (should (equal (agent-workspace-agent-panel-names (agent-workspace-agent "ada" project))
                   '("logs" "tests" "try")))
    (should (eq (agent-workspace-agent-state (agent-workspace-agent "sam" project)) 'asleep))))

;; ====== A ROUND TRIP ======

(ert-deftest agent-workspace-saved/a-crew-round-trips ()
  "Written, read back, started again: the same crew (a model, a mode, a
kind, asleep, a loop, panels), layout (selected, open, minimap, the
Activity panel folded), talk and sources_off; written again after, the same text."
  (agent-workspace-test-aws2-panels "round-trip"
    (let ((agent-workspace-kinds (append agent-workspace-kinds '((robot :config ignore))))
          (agent-workspace--talk (make-hash-table :test #'equal))
          (agent-workspace--sources-off (make-hash-table :test #'equal))
          (agent-workspace--minimap-shown (make-hash-table :test #'equal)))
      ;; Its looks and its watch on .beads not here (see its-loops-read-again).
      (cl-letf (((symbol-function 'agent-workspace--dispatch-soon) #'ignore)
                ((symbol-function 'agent-workspace--beads-watch-update) #'ignore))
        (agent-workspace-open t)
        (let ((ada (agent-workspace-create :role "builder" :name "ada" :model "opus" :mode "plan"
                                           :effort "high"))
              (ken (agent-workspace-create :worker t :name "ken" :colour "green"))
              (sam (agent-workspace-create :role "investigator" :name "sam" :kind 'robot)))
          (agent-workspace-test-saved--open-panel ada "logs")
          (agent-workspace-test-saved--open-panel ada "tests")
          (setf (agent-workspace-agent-loop ken) t)
          (agent-workspace-sleep ken)
          (agent-workspace-select sam))
        (agent-workspace--talk-set project 'off)
        (agent-workspace--inbox-set-sources-off project '(("ci" . "#all") ("cal" . "ada")))
        (agent-workspace--minimap-set project nil)
        (agent-workspace-crew-save project)
        (let ((text (agent-workspace-test-saved--file project)))
          (should (equal (agent-workspace-crew-read project)
                         '((:agents ((:name "ada" :role "builder" :colour "blue" :model "opus" :mode "plan"
                                      :effort "high" :panels ("logs" "tests"))
                                     (:name "sam" :role "investigator" :colour "magenta" :kind robot)
                                     (:name "ken" :worker t :colour "green" :asleep t :loop t))
                            :layout (:view stage :activity folded :selected "sam" :open t :minimap nil)
                            :messages (:talk off :sources-off (("ci" . "#all") ("cal" . "ada")))
                            :settings nil))))
          (with-current-buffer (agent-workspace--issues-buffer project)
            (agent-workspace-quit))
          (should-not (agent-workspace-agents project))
          (clrhash agent-workspace--talk)
          (clrhash agent-workspace--sources-off)
          (clrhash agent-workspace--minimap-shown)
          (let ((app (agent-workspace-open t))
                (ada (agent-workspace-agent "ada" project))
                (ken (agent-workspace-agent "ken" project))
                (sam (agent-workspace-agent "sam" project)))
            (should (equal (list (agent-workspace-agent-model ada) (agent-workspace-agent-mode ada)
                                 (agent-workspace-agent-effort ada) (agent-workspace-agent-panel-names ada))
                           '("opus" "plan" "high" ("logs" "tests"))))
            (should (equal (list (agent-workspace-agent-colour ken) (agent-workspace-agent-state ken)
                                 (agent-workspace-agent-loop ken))
                           '("green" asleep t)))
            (should (eq (agent-workspace-agent-kind sam) 'robot))
            (should (eq (agent-workspace--talk-switch project) 'off))
            (should (equal (agent-workspace-inbox-sources-off project) '(("ci" . "#all") ("cal" . "ada"))))
            (should-not (agent-workspace-minimap-shown-p project))
            (should (eq (agent-workspace--app-selected app) sam))
            (should (eq (agent-workspace--app-open app) sam)))
          (agent-workspace-crew-save project)
          (should (equal (agent-workspace-test-saved--file project) text)))))))

(ert-deftest agent-workspace-saved/the-activity-panel-kept ()
  "crew.json keeps the Activity panel open on the stage (\"activity\":
\"open\", no agent's pane open), full size (\"full\") or folded
\(\"folded\"); a crew started again from it shows it so.  An older file's
room under the stage (\"room\": \"open\") read without a warning, not
written again, the panel folded."
  (agent-workspace-test-saved "activity"
    (let ((agent-workspace--activity-pane-shown t)
          (agent-workspace--activity-pane-opened (make-hash-table :test #'eq :weakness 'key))
          (warnings nil))
      (cl-letf (((symbol-function 'display-warning) (lambda (_type message &rest _) (push message warnings))))
        (cl-flet ((file () (agent-workspace-test-saved--file project))
                  (again ()
                    (with-current-buffer (agent-workspace--issues-buffer project)
                      (agent-workspace-quit))
                    (agent-workspace-open t)))
          (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [{\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\"}],
 \"layout\": {\"view\": \"stage\", \"room\": \"open\", \"selected\": \"ada\", \"open\": true}}
")
          (let ((app (agent-workspace-open t)))
            (should-not warnings)
            (should-not (agent-workspace--activity-pane-open-p app))
            (should (eq (agent-workspace--app-open app) (agent-workspace-agent "ada" project)))
            (agent-workspace-crew-save project)
            (should (string-search "\"activity\": \"folded\"" (file)))
            (should-not (string-search "\"room\"" (file)))
            ;; Open: kept, open again.
            (agent-workspace--activity-pane-open app)
            (agent-workspace-crew-save project)
            (should (string-search "\"activity\": \"open\"" (file)))
            (should (string-search "\"open\": false" (file))))
          (let ((app (again)))
            (should (agent-workspace--activity-pane-open-p app))
            (should-not (agent-workspace--app-open app))
            (should (eq (agent-workspace--app-view app) 'stage))
            (should (get-buffer-window (agent-workspace--room-buffer project)))
            ;; Full size: kept, full size again.
            (with-current-buffer (agent-workspace--room-buffer project)
              (agent-workspace-activity-pane-full))
            (agent-workspace-crew-save project)
            (should (string-search "\"activity\": \"full\"" (file))))
          (let ((app (again)))
            (should (eq (agent-workspace--app-view app) 'activity))
            (should (get-buffer-window (agent-workspace--room-buffer project)))
            (should-not (get-buffer-window (agent-workspace-agent-buffer (agent-workspace-agent "ada" project))))
            ;; Folded: kept, folded again.
            (agent-workspace--activity-pane-toggle app)
            (agent-workspace-crew-save project)
            (should (string-search "\"activity\": \"folded\"" (file))))
          (let ((app (again)))
            (should (eq (agent-workspace--app-view app) 'stage))
            (should-not (agent-workspace--activity-pane-open-p app))
            (should-not (get-buffer-window (agent-workspace--room-buffer project)))
            (should-not warnings)))))))

(ert-deftest agent-workspace-saved/an-old-crew-file-left-alone ()
  "The crew's file before crew.json, .agent-workspace/crew.el, neither read
nor touched: no crew started from it, nothing written beside it."
  (agent-workspace-test-saved "old"
    (let ((old (expand-file-name ".agent-workspace/crew.el" project))
          (text "(agent-workspace-crew
 :version 1
 :agents ((:name \"ada\" :role \"builder\" :colour \"blue\"))
 :layout (:selected \"ada\" :open t))
"))
      (make-directory (file-name-directory old) t)
      (write-region text nil old nil 'silent)
      (agent-workspace-open t)
      (should-not (agent-workspace-agents project))
      (agent-workspace-create :role "builder" :name "ken")
      (should (string-search "{\"name\": \"ken\"" (agent-workspace-test-saved--file project)))
      (should-not (string-search "ada" (agent-workspace-test-saved--file project)))
      (should (equal (directory-files (file-name-directory old) nil directory-files-no-dot-files-regexp)
                     '("crew.el")))
      (should (equal (with-temp-buffer (insert-file-contents old) (buffer-string)) text)))))

;; ====== FAVOURITES ======

(defconst agent-workspace-test-saved--older-crew "{
  \"version\": 2,
  \"agents\": [
    {
      \"name\": \"linus\",
      \"role\": \"builder\",
      \"colour\": \"blue\",
      \"loop\": true
    },
    {
      \"name\": \"ada\",
      \"role\": \"lead\",
      \"colour\": \"white\"
    },
    {
      \"name\": \"grace\",
      \"role\": \"maintainer\",
      \"colour\": \"cyan\",
      \"loop\": true
    }
  ],
  \"layout\": {
    \"view\": \"stage\",
    \"room\": \"closed\",
    \"selected\": \"ada\",
    \"open\": true,
    \"minimap\": true,
    \"talk\": \"on\",
    \"sources_off\": []
  }
}
"
  "A crew.json from before favourites: the doom project's, as it was then.")

(ert-deftest agent-workspace-saved/an-older-crew-file-its-lead-a-favourite ()
  "A crew.json without favourites (version 2, the doom project's: linus the
builder and grace the maintainer looping, ada the lead): linus a worker,
grace's loop off, its role having no labels, no warning, nothing lost; ada, the lead, a favourite, first on the stage,
nothing marked; written again, no favourites in it, the same crew."
  (agent-workspace-test-saved "older-favourites"
    (let ((agent-workspace-loop t)
          (agent-workspace--talk (make-hash-table :test #'equal))
          (agent-workspace--sources-off (make-hash-table :test #'equal))
          (agent-workspace--minimap-shown (make-hash-table :test #'equal))
          (warnings nil))
      (make-directory (expand-file-name ".agent-workspace/roles" project) t)
      (write-region "---\ndescription: changes the libraries\n---\nMaintain them.\n" nil
                    (expand-file-name ".agent-workspace/roles/maintainer.md" project))
      (agent-workspace-test-saved--write project agent-workspace-test-saved--older-crew)
      (let ((read (agent-workspace-crew-read project)))
        (should (equal read
                       '((:agents ((:name "linus" :role "builder" :colour "blue" :loop t)
                                   (:name "ada" :role "lead" :colour "white")
                                   (:name "grace" :role "maintainer" :colour "cyan" :loop t))
                          :layout (:view stage :room closed :selected "ada" :open t :minimap t)
                          :messages (:talk on :sources-off nil)))))
        ;; Its loops' looks and its watch on .beads not here (see
        ;; its-loops-read-again).
        (cl-letf (((symbol-function 'agent-workspace--dispatch-soon) #'ignore)
                  ((symbol-function 'agent-workspace--beads-watch-update) #'ignore)
                  ((symbol-function 'display-warning) (lambda (_type message &rest _) (push message warnings))))
          (let* ((app (agent-workspace-open t))
                 (ada (agent-workspace-agent "ada" project)))
            (should-not warnings)
            (should (equal (mapcar (lambda (agent)
                                     (list (agent-workspace-agent-name agent) (agent-workspace-agent-role agent)
                                           (agent-workspace-agent-colour agent) (agent-workspace-agent-loop agent)
                                           (agent-workspace-agent-state agent)))
                                   (agent-workspace--ordered project))
                           '(("linus" "builder" "blue" t desk) ("ada" "lead" "white" nil desk)
                             ("grace" "maintainer" "cyan" nil desk))))
            (should (eq (agent-workspace--favourites-saved project) :lead))
            (should (equal (agent-workspace--favourites project) (list ada)))
            (should (equal (mapcar #'agent-workspace-agent-name (agent-workspace--stage-ordered project))
                           '("ada" "linus" "grace")))
            (should (eq (agent-workspace--app-selected app) ada))
            (should (eq (agent-workspace--app-open app) ada))
            (should (eq (agent-workspace--talk-switch project) 'on))
            (should (agent-workspace-minimap-shown-p project))
            (should-not (agent-workspace--activity-pane-open-p app))))
        ;; Written again: no favourites, the same crew, its room under the
        ;; stage gone (the Activity panel folded in its place).
        (agent-workspace-crew-save project)
        (should-not (string-search "favourites" (agent-workspace-test-saved--file project)))
        (should (equal (agent-workspace-crew-read project)
                       '((:agents ((:name "linus" :worker t :role "builder" :colour "blue" :loop t)
                                   (:name "ada" :role "lead" :colour "white")
                                   (:name "grace" :role "maintainer" :colour "cyan"))
                          :layout (:view stage :activity folded :selected "ada" :open t :minimap t)
                          :messages (:talk on :sources-off nil)
                          :settings nil))))))))

(ert-deftest agent-workspace-saved/favourites-kept ()
  "Nothing marked: no favourites in crew.json.  One marked (*): written, the
lead's name first, it after; the lead unmarked, it alone; none, an empty
list.  Each kept as the crew closes and opens again (this Emacs's state
gone: crew.json's), the lead unmarked staying so."
  (agent-workspace-test-saved "favourites-kept"
    (cl-flet ((mark (agent)
                (with-current-buffer (agent-workspace--bar-buffer agent)
                  (agent-workspace-favourite-here)))
              (again ()
                (with-current-buffer (agent-workspace--issues-buffer project)
                  (agent-workspace-quit))
                (should-not (agent-workspace-agents project))
                (clrhash agent-workspace--favourites)
                (agent-workspace-open t)
                (mapcar #'agent-workspace-agent-name (agent-workspace--stage-ordered project)))
              (said ()
                (let ((text (agent-workspace-test-saved--file project)))
                  (and (string-match "\"favourites\": \\(.*\\),\n" text) (match-string 1 text)))))
      (agent-workspace-open t)
      (agent-workspace-create :role "builder" :name "ada")
      (agent-workspace-create :role "lead" :name "lea")
      (agent-workspace-create :role "builder" :name "ken")
      (should-not (said))
      (mark (agent-workspace-agent "ken" project))
      (should (equal (said) "[\"lea\", \"ken\"]"))
      (should (equal (again) '("lea" "ken" "ada")))
      (mark (agent-workspace-agent "lea" project))
      (should (equal (said) "[\"ken\"]"))
      (should (equal (again) '("ken" "ada" "lea")))
      (mark (agent-workspace-agent "ken" project))
      (should (equal (said) "[]"))
      (should (equal (again) '("ada" "ken" "lea")))
      (should-not (agent-workspace--favourites project)))))

(ert-deftest agent-workspace-saved/favourites-read ()
  "crew.json's favourites: a list of agents' names, in the order marked; a
name of none of its agents kept as read, left out once written; not a
list of names, said and ignored (its lead then)."
  (agent-workspace-test-saved "favourites-read"
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}, {\"name\": \"lea\", \"role\": \"lead\"}],
 \"favourites\": [\"ada\", \"bob\", \"ada\"]}
")
    (should (equal (agent-workspace-crew-read project)
                   '((:agents ((:name "ada" :role "builder") (:name "lea" :role "lead")) :layout nil
                      :favourites ("ada" "bob")))))
    (agent-workspace-open t)
    (should (equal (mapcar #'agent-workspace-agent-name (agent-workspace--favourites project)) '("ada")))
    (agent-workspace-crew-save project)
    (should (string-search "\"favourites\": [\"ada\"]" (agent-workspace-test-saved--file project)))
    (dolist (wrong '("\"ada\"" "[\"ada\", 3]" "[\"Ada\"]" "null"))
      (agent-workspace-test-saved--write
       project (format "{\"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}], \"favourites\": %s}\n" wrong))
      (should (equal (agent-workspace-crew-read project)
                     (list '(:agents ((:name "ada" :role "builder")) :layout nil)
                           (format "crew.json: its favourites %s aren't a list of agents' names: ignored"
                                   (agent-workspace--crew-json
                                    (json-parse-string wrong :array-type 'array :null-object nil)))))))))

(ert-deftest agent-workspace-saved/monitors-paused ()
  "crew.json's monitors paused: their names, read, written back as one is
paused or resumed; kept as the crew closes and opens again (this Emacs's
own forgotten); none paused, no key.  Not {\"paused\": [names]}: said and
ignored.  A crew.json without it reads as it did: none paused."
  (agent-workspace-test-saved "monitors-paused"
    (let ((agent-workspace--monitors (make-hash-table :test #'equal))
          (agent-workspace--monitors-paused (make-hash-table :test #'equal))
          (folder (expand-file-name ".agent-workspace/monitors/" project)))
      (cl-flet ((paused ()
                  (plist-get (plist-get (json-parse-string
                                         (with-temp-buffer
                                           (insert-file-contents (agent-workspace-test-saved--path project))
                                           (buffer-string))
                                         :object-type 'plist :array-type 'list)
                                        :monitors)
                             :paused))
                (statuses ()
                  (mapcar (lambda (m) (list (plist-get m :name) (plist-get m :status)))
                          (agent-workspace-monitors project))))
        (make-directory folder t)
        (dolist (name '("other" "stuck-on-issue"))
          (with-temp-file (expand-file-name (concat name ".el") folder)
            (insert "(agent-workspace-monitor :when (:stuck) :do (:tell-user))\n")))
        (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}],
 \"monitors\": {\"paused\": [\"stuck-on-issue\", \"stuck-on-issue\"]}}
")
        (should (equal (agent-workspace-crew-read project)
                       '((:agents ((:name "ada" :role "builder")) :layout nil :paused-monitors ("stuck-on-issue")))))
        (agent-workspace-open t)
        (should (equal (statuses) '(("other" untrusted) ("stuck-on-issue" paused))))
        (agent-workspace-monitor-pause project "other")
        (should (equal (paused) '("stuck-on-issue" "other")))
        (with-current-buffer (agent-workspace--issues-buffer project)
          (agent-workspace-quit))
        (should-not (agent-workspace-agents project))
        (clrhash agent-workspace--monitors-paused)
        (agent-workspace-open t)
        (should (equal (statuses) '(("other" paused) ("stuck-on-issue" paused))))
        (agent-workspace-monitor-resume project "stuck-on-issue")
        (agent-workspace-monitor-resume project "other")
        (should-not (paused))
        (should-not (string-search "monitors" (with-temp-buffer
                                                (insert-file-contents (agent-workspace-test-saved--path project))
                                                (buffer-string))))
        (dolist (wrong '("[\"stuck-on-issue\"]" "{\"paused\": \"stuck-on-issue\"}" "{\"paused\": [3]}"))
          (agent-workspace-test-saved--write
           project (format "{\"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}], \"monitors\": %s}\n" wrong))
          (should (equal (agent-workspace-crew-read project)
                         (list '(:agents ((:name "ada" :role "builder")) :layout nil)
                               (format "crew.json: its monitors %s aren't {\"paused\": [their names]}: ignored"
                                       (agent-workspace--crew-json
                                        (json-parse-string wrong :object-type 'plist :array-type 'array)))))))
        (agent-workspace-test-saved--write
         project "{\"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}], \"monitors\": {\"paused\": [], \"on\": 1}}\n")
        (should (equal (agent-workspace-crew-read project)
                       '((:agents ((:name "ada" :role "builder")) :layout nil :paused-monitors nil)
                         "crew.json: its monitors' \"on\": unknown, ignored")))
        (agent-workspace-test-saved--write project "{\"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}]}\n")
        (should (equal (agent-workspace-crew-read project) '((:agents ((:name "ada" :role "builder")) :layout nil))))))))

(ert-deftest agent-workspace-saved/favourites-read-again ()
  "gR: the favourites crew.json says now, the stage in their order; none
said, its lead again."
  (agent-workspace-test-saved "favourites-reload"
    (agent-workspace-open t)
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-create :role "lead" :name "lea")
    (agent-workspace-create :role "builder" :name "ken")
    (cl-flet ((reload (favourites)
                (agent-workspace-test-saved--write
                 project (format "{\"version\": 2,
 \"agents\": [{\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\"},
  {\"name\": \"lea\", \"role\": \"lead\", \"colour\": \"white\"},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\"}]%s}
" favourites))
                (with-current-buffer (agent-workspace--issues-buffer project)
                  (agent-workspace-crew-reload))
                (mapcar (lambda (window) (agent-workspace-agent-name (window-parameter window 'agent-workspace-pane)))
                        (seq-filter (lambda (window) (agent-workspace-agent-p (window-parameter window 'agent-workspace-pane)))
                                    (window-list nil 'nomini (frame-first-window))))))
      (should (equal (reload ", \"favourites\": [\"ken\", \"ada\"]") '("ken" "ada" "lea")))
      (should (equal (agent-workspace--favourite-names project) '("ken" "ada")))
      (should (equal (reload "") '("lea" "ada" "ken")))
      (should (eq (agent-workspace--favourites-saved project) :lead)))))

;; ====== OTHER PACKAGES' SETTINGS ======

(defun agent-workspace-test-saved--as-is (project &optional text)
  "PROJECT's crew.json (or TEXT) as JSON has it, to be written back."
  (agent-workspace--crew-json-as-is
   (or text (with-temp-buffer (insert-file-contents (agent-workspace-test-saved--path project))
                              (buffer-string)))))

(defun agent-workspace-test-saved--messages (project &optional text)
  "The messages of the settings of PROJECT's crew.json (or TEXT), as JSON."
  (plist-get (plist-get (agent-workspace-test-saved--as-is project text) :settings) :messages))

(defun agent-workspace-test-saved--settings (project &optional text)
  "The settings of PROJECT's crew.json (or TEXT) as JSON has them, but its
messages', which every crew written has."
  (agent-workspace--crew-plist-with (plist-get (agent-workspace-test-saved--as-is project text) :settings)
                                    :messages :remove))

(ert-deftest agent-workspace-saved/other-packages-settings ()
  "Other packages' settings, by package (\"settings\": {\"telegram\":
{...}}): read with the rest, before the crew runs too; written back as
they are (false, null, {}, an array, a float) as the crew changes, closes
and opens again; set and removed through the API, written as the crew is
while it runs, and at once, the rest of the file as it was, once it
closed; set by hand, read again with gR.  Each change told to
`agent-workspace-crew-setting-functions', only when it changed."
  (agent-workspace-test-saved "settings"
    (let* ((agent-workspace--crew-seen (make-hash-table :test #'equal))
           (agent-workspace--crew-stale-said (make-hash-table :test #'equal))
           (settings "{\"telegram\": {\"threads\": \"on-demand\", \"quiet\": false, \"none\": null, \"empty\": {}, \"list\": [1, \"a\", true]}, \"other\": {\"x\": 1.5}}")
           (as-read (plist-get (agent-workspace-test-saved--as-is
                                project (format "{\"settings\": %s}" settings))
                               :settings))
           (told nil)
           (agent-workspace-crew-setting-functions
            (list (lambda (root package key)
                    (should (equal root project))
                    (push (list package key) told)))))
      (cl-flet ((setting (key &optional default)
                  (agent-workspace-crew-setting project 'telegram key default))
                (saved () (agent-workspace-test-saved--settings project)))
        (agent-workspace-test-saved--write
         project (format "{\"version\": 2,
 \"agents\": [{\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\"}],
 \"settings\": %s}
" settings))
        (should (equal (plist-get (car (agent-workspace-crew-read project t)) :settings) as-read))
        ;; Read before the crew runs (only looked at).
        (should (equal (setting 'threads "per-agent") "on-demand"))
        (should (equal (setting 'quiet t) nil))
        (should (equal (setting 'none t) nil))
        (should (equal (setting 'empty t) nil))
        (should (equal (setting 'list) [1 "a" t]))
        (should (equal (setting 'missing "per-agent") "per-agent"))
        (should (equal (agent-workspace-crew-setting project 'other 'x) 1.5))
        (should (equal (agent-workspace-crew-setting project 'nobody 'x 7) 7))
        ;; The crew opened and changing: written back as they were.
        (agent-workspace-open t)
        (agent-workspace-create :role "builder" :name "ken")
        (should (string-search "\"name\": \"ken\"" (agent-workspace-test-saved--file project)))
        (should (equal (saved) as-read))
        (should-not told)
        ;; Set while it runs: written; the same again, or false as nil,
        ;; nothing told.
        (agent-workspace-crew-setting-set project 'telegram 'threads "per-agent")
        (agent-workspace-crew-setting-set project 'telegram 'threads "per-agent")
        (agent-workspace-crew-setting-set project 'telegram 'quiet nil)
        (agent-workspace-crew-setting-set project 'mine 'deep '(:a [1 nil] :b "x"))
        (should (equal (nreverse told) '((telegram threads) (mine deep))))
        (should (equal (plist-get (saved) :telegram)
                       (plist-put (copy-sequence (plist-get as-read :telegram)) :threads "per-agent")))
        (should (equal (plist-get (saved) :mine) '(:deep (:a [1 :false] :b "x"))))
        (should (equal (agent-workspace-crew-setting project 'mine 'deep) '(:a [1 nil] :b "x")))
        (should-error (agent-workspace-crew-setting-set project 'mine 'deep '("a" "b")) :type 'user-error)
        ;; Closed: kept; set then, written at once, the rest as it was.
        (with-current-buffer (agent-workspace--issues-buffer project)
          (agent-workspace-quit))
        (should-not (agent-workspace-agents project))
        (let ((before (agent-workspace-test-saved--as-is project)))
          (should (equal (plist-get (saved) :mine) '(:deep (:a [1 :false] :b "x"))))
          (setq told nil)
          (agent-workspace-crew-setting-set project 'telegram 'threads "on-demand")
          (agent-workspace-crew-setting-remove project 'mine 'deep)
          (agent-workspace-crew-setting-remove project 'mine 'deep)
          (should (equal (nreverse told) '((telegram threads) (mine deep))))
          (should (equal (saved) as-read))
          (should (equal (agent-workspace--crew-plist-with (agent-workspace-test-saved--as-is project)
                                                           :settings :remove)
                         (agent-workspace--crew-plist-with before :settings :remove)))
          (should (equal (agent-workspace-test-saved--messages project) '(:talk "on" :sources_off []))))
        ;; Opened again: as they were, nothing told.
        (setq told nil)
        (agent-workspace-open t)
        (should (equal (mapcar #'agent-workspace-agent-name (agent-workspace--ordered project)) '("ada" "ken")))
        (should (equal (setting 'threads) "on-demand"))
        (should-not told)
        ;; Changed by hand, read again (gR): told.
        (agent-workspace-test-saved--write
         project (replace-regexp-in-string
                  "\"x\": 1.5" "\"x\": 2"
                  (replace-regexp-in-string "\"on-demand\"" "\"all\""
                                            (with-temp-buffer
                                              (insert-file-contents (agent-workspace-test-saved--path project))
                                              (buffer-string)))))
        (with-current-buffer (agent-workspace--issues-buffer project)
          (agent-workspace-crew-reload))
        (should (equal (nreverse told) '((telegram threads) (other x))))
        (should (equal (setting 'threads) "all"))
        (should (equal (agent-workspace-crew-setting project 'other 'x) 2))
        (agent-workspace-create :role "builder" :name "sam")
        (should (equal (plist-get (plist-get (saved) :telegram) :threads) "all")))))
  ;; None yet, no crew: crew.json made with them alone; then the crew's.
  (agent-workspace-test-saved "settings-alone"
    (agent-workspace-crew-setting-set project 'telegram 'threads "on-demand")
    (should (equal (with-temp-buffer
                     (insert-file-contents (agent-workspace-test-saved--path project))
                     (buffer-string))
                   "{
  \"version\": 2,
  \"agents\": [],
  \"settings\": {
    \"telegram\": {
      \"threads\": \"on-demand\"
    }
  }
}
"))
    (agent-workspace-crew-setting-remove project 'telegram 'threads)
    (should-not (string-search "settings" (agent-workspace-test-saved--file project)))
    (agent-workspace-crew-setting-set project 'telegram 'threads "on-demand")
    (agent-workspace-open t)
    (should-not (agent-workspace-agents project))
    (agent-workspace-create :role "builder" :name "ada")
    (let ((saved (agent-workspace-test-saved--as-is project)))
      (should (equal (aref (plist-get saved :agents) 0) '(:name "ada" :role "builder" :colour "blue")))
      (should (equal (plist-get saved :settings)
                     '(:messages (:talk "on" :sources_off []) :telegram (:threads "on-demand"))))))
  ;; Made while the crew doesn't run (no app): kept beside it.
  (agent-workspace-test-saved "settings-made-meanwhile"
    (agent-workspace-test-saved--write
     project "{\"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}], \"settings\": {\"telegram\": {\"threads\": \"on-demand\"}}}\n")
    (agent-workspace-create :role "builder" :name "ken")
    (should (equal (agent-workspace-test-saved--settings project) '(:telegram (:threads "on-demand")))))
  ;; Not a crew: refused, the file as it was.
  (agent-workspace-test-saved "settings-not-a-crew"
    (agent-workspace-test-saved--write project "{\"agents\": [\n")
    (should-error (agent-workspace-crew-setting-set project 'telegram 'threads "on-demand") :type 'user-error)
    (should (equal (agent-workspace-test-saved--file project) "{\"agents\": [\n"))))

(ert-deftest agent-workspace-saved/scaling-options-kept ()
  "Scaling's options, yours (the switch false) over the project's: so, and
still so once the crew is saved, closed and opened again; an edit of
either file read with gR, which says its mistakes, as opening does."
  (agent-workspace-test-saved "scaling-options"
    (let ((agent-workspace--crew-seen (make-hash-table :test #'equal))
          (agent-workspace--scaling-said (make-hash-table :test #'equal))
          (mine '(:enabled :false :add_after_minutes 0.5 :exclude_roles [] :roles (:builder (:max 2))))
          (said nil))
      (cl-letf (((symbol-function 'display-warning) (lambda (_ message &rest _) (push message said))))
        (cl-flet ((option (key) (plist-get (agent-workspace-scaling-options project) key))
                  (scaling () (plist-get (plist-get (agent-workspace-test-saved--as-is project) :settings) :scaling))
                  (reload () (with-current-buffer (agent-workspace--issues-buffer project)
                               (agent-workspace-crew-reload))))
          (agent-workspace-test-saved--write-project
           project "{\"agents\": [], \"settings\": {\"scaling\": {\"enabled\": true, \"max_agents\": 4, \"add_after_minutes\": 3}}}")
          (agent-workspace-test-saved--write
           project "{\"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}], \"settings\": {\"scaling\":
 {\"enabled\": false, \"add_after_minutes\": 0.5, \"exclude_roles\": [], \"roles\": {\"builder\": {\"max\": 2}}}}}")
          (cl-flet ((as-set ()
                      (should-not (option :enabled))
                      (should (equal (option :add-after-minutes) 0.5))
                      (should (equal (option :max-agents) 4))
                      (should (equal (option :roles) '(("builder" :max 2))))
                      (should (equal (scaling) mine))))
            (as-set)
            (agent-workspace-open t)
            (agent-workspace-create :role "builder" :name "ken")
            (should (string-search "\"ken\"" (agent-workspace-test-saved--file project)))
            (as-set)
            (should (equal (agent-workspace-test-saved--again project) '("ada" "ken")))
            (as-set))
          (should-not said)
          ;; By hand, a mistake in the project's too.
          (agent-workspace-test-saved--write-project
           project "{\"agents\": [], \"settings\": {\"scaling\": {\"max_agents\": 6, \"max_agent\": 4}}}")
          (agent-workspace-test-saved--write
           project (string-replace "\"enabled\": false" "\"enabled\": true"
                                   (with-temp-buffer
                                     (insert-file-contents (agent-workspace-test-saved--path project))
                                     (buffer-string))))
          (reload)
          (should (option :enabled))
          (should (equal (option :max-agents) 6))
          (let ((mistake '(".agent-workspace/crew.json: its settings' scaling: unknown key \"max_agent\": ignored")))
            (should (equal said mistake))
            (setq said nil)
            (agent-workspace-test-saved--again project)
            (should (option :enabled))
            (should (equal said mistake))))))))

(ert-deftest agent-workspace-saved/the-project-s-scaling-left-as-it-is ()
  "Saving the crew as the project's: its file's settings' scaling as it is
there, an edit not read yet and mistakes too, yours never in it; none
there, none written.  Not JSON: refused, the file as it was."
  (agent-workspace-test-saved "save-project-scaling"
    (cl-flet ((save () (agent-workspace-crew-save-project project))
              (settings () (agent-workspace-test-saved--settings
                            project (agent-workspace-test-saved--project-text project))))
      (agent-workspace-create :role "builder" :name "ada")
      (agent-workspace-crew-setting-set project 'scaling 'enabled t)
      (agent-workspace-crew-setting-set project 'scaling 'max_agents 3)
      ;; No file; then one without scaling.
      (save)
      (should-not (settings))
      (agent-workspace-crew-setting-set project 'telegram 'threads "on-demand")
      (save)
      (should (equal (settings) '(:telegram (:threads "on-demand"))))
      (pcase-dolist (`(,json . ,scaling)
                     '(("{\"enabled\": false, \"max_agents\": \"8\", \"x\": null}"
                        . (:enabled :false :max_agents "8" :x :null))
                       ("{}" . nil)
                       ("3" . 3)))
        (agent-workspace-test-saved--write-project
         project (format "{\"agents\": [], \"settings\": {\"scaling\": %s, \"telegram\": {\"pin\": true}}}" json))
        (save)
        (should (plist-member (settings) :scaling))
        (should (equal (plist-get (settings) :scaling) scaling))
        (should (equal (plist-get (plist-get (settings) :telegram) :threads) "on-demand"))
        (should-not (plist-get (save) :changed)))
      ;; Yours, still yours.
      (should (equal (agent-workspace-crew-setting project 'scaling 'max_agents) 3))
      (agent-workspace-test-saved--write-project project "{\"agents\": [\n")
      (should-error (save) :type 'user-error)
      (should (equal (agent-workspace-test-saved--project-text project) "{\"agents\": [\n")))))

(ert-deftest agent-workspace-saved/the-coordinator-s-settings-kept ()
  "The coordinator's steps_at_once: each file's left as it is as the crew is
written, saved as the project's, closed and opened again.  An edit is read
with gR, which has the coordinator look, and says its mistakes, as opening
does."
  (agent-workspace-test-saved "coordinator-settings"
    (let ((said nil)
          (changed nil))
      (cl-letf (((symbol-function 'display-warning) (lambda (_ message &rest _) (push message said)))
                ((symbol-function 'agent-workspace--steps-limit-changed) (lambda (project) (push project changed))))
        (cl-flet ((ours (json) (agent-workspace-test-saved--write-project
                                project (format "{\"agents\": [], \"settings\": {\"coordinator\": %s}}" json)))
                  (kept (mine ours)
                    (should (equal (plist-get (agent-workspace-test-saved--settings project) :coordinator) mine))
                    (should (equal (plist-get (agent-workspace-test-saved--settings
                                               project (agent-workspace-test-saved--project-text project))
                                              :coordinator)
                                   ours)))
                  (reload () (with-current-buffer (agent-workspace--issues-buffer project)
                               (agent-workspace-crew-reload))))
          (ours "{\"steps_at_once\": 4}")
          (agent-workspace-test-saved--write
           project "{\"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}], \"settings\": {\"coordinator\": {\"steps_at_once\": 3}}}")
          (agent-workspace-open t)
          (agent-workspace-create :role "builder" :name "ken")
          (agent-workspace-crew-save-project project)
          (kept '(:steps_at_once 3) '(:steps_at_once 4))
          (agent-workspace-test-saved--again project)
          (should (= (agent-workspace--steps-most project) 3))
          (should-not said)
          (setq changed nil)
          (agent-workspace-test-saved--write
           project (string-replace "\"steps_at_once\": 3" "\"steps_at_once\": 5"
                                   (with-temp-buffer
                                     (insert-file-contents (agent-workspace-test-saved--path project))
                                     (buffer-string))))
          (should (= (agent-workspace--steps-most project) 3))
          (reload)
          (should (= (agent-workspace--steps-most project) 5))
          (should (equal changed (list project)))
          ;; A mistake in the project's: said, and left there by a save.
          (ours "{\"steps_at_once\": 4, \"steps\": 1}")
          (reload)
          (let ((mistake '(".agent-workspace/crew.json: its settings' coordinator: unknown key \"steps\": ignored")))
            (should (equal said mistake))
            (setq said nil)
            (agent-workspace-crew-save-project project)
            (kept '(:steps_at_once 5) '(:steps_at_once 4 :steps 1))
            (agent-workspace-test-saved--again project)
            (should (equal said mistake))))))))

(ert-deftest agent-workspace-saved/wrong-settings-said ()
  "Settings that aren't an object, or a package's that isn't: said, left
out; the rest read."
  (agent-workspace-test-saved "wrong-settings"
    (agent-workspace-test-saved--write
     project "{\"agents\": [], \"settings\": [\"telegram\"]}\n")
    (should (equal (agent-workspace-crew-read project)
                   '((:agents nil :layout nil :settings nil)
                     "crew.json: its settings [\"telegram\"] aren't an object, a package's settings each: ignored")))
    (agent-workspace-test-saved--write
     project "{\"agents\": [], \"settings\": {\"telegram\": \"on-demand\", \"mine\": {\"on\": true}}}\n")
    (should (equal (agent-workspace-crew-read project)
                   '((:agents nil :layout nil :settings (:mine (:on t)))
                     "crew.json: its settings' \"telegram\" \"on-demand\" isn't an object: ignored")))))

;; ====== TALK AND SOURCES_OFF, IN ITS SETTINGS ======

(ert-deftest agent-workspace-saved/messages-in-the-settings-or-an-older-layout ()
  "talk and sources_off, each in the settings' messages or an older file's
layout, in crew.json and in the project's: crew.json's first wherever it
has it, then the project's; in one file, the settings' over the layout's.
Neither left among the layout or other packages' settings."
  (agent-workspace-test-saved "messages-places"
    (cl-flet* ((file (settings layout)
                 (format "{\"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}]%s%s}\n"
                         (if layout (format ", \"layout\": %s" layout) "")
                         (if settings (format ", \"settings\": {\"messages\": %s}" settings) "")))
               (read (mine ours)
                 (agent-workspace-test-saved--write project (apply #'file mine))
                 (agent-workspace-test-saved--write-project project (apply #'file ours))
                 (pcase-let ((`(,crew . ,problems) (agent-workspace-crew-read project)))
                   (should-not problems)
                   (should-not (plist-get crew :layout))
                   (should-not (plist-get crew :settings))
                   (should-not (plist-get crew :project-settings))
                   (plist-get crew :messages))))
      (let ((ask "{\"talk\": \"ask\", \"sources_off\": [[\"ci\", \"#all\"]]}")
            (off "{\"talk\": \"off\", \"sources_off\": []}"))
        ;; Each place over each of the project's.
        (dolist (mine `((,off nil) (nil ,off)))
          (dolist (ours `((,ask nil) (nil ,ask)))
            (should (equal (read mine ours) '(:talk off :sources-off nil)))
            (should (equal (read '(nil nil) ours) '(:talk ask :sources-off (("ci" . "#all")))))))
        ;; Both in one file: its settings'.
        (should (equal (read (list off ask) '(nil nil)) '(:talk off :sources-off nil)))
        ;; Key by key: one in each place, the last the project's.
        (should (equal (read '("{\"talk\": \"off\"}" nil) `(nil ,ask))
                       '(:talk off :sources-off (("ci" . "#all")))))
        (should (equal (read '("{\"talk\": \"off\"}" "{\"sources_off\": [[\"cal\", \"ada\"]]}") `(,ask nil))
                       '(:talk off :sources-off (("cal" . "ada")))))))))

(ert-deftest agent-workspace-saved/messages-written-in-the-settings ()
  "An older file's talk and sources_off, once saved: in the settings'
messages only, the rest kept (an unknown key there too).  Changed in the
app: written there, and so once it's opened again.  Changed by hand: read
with gR.  The project's file left as it was until the crew is saved there,
then the same."
  (agent-workspace-test-saved "messages-written"
    (let ((agent-workspace--talk (make-hash-table :test #'equal))
          (agent-workspace--sources-off (make-hash-table :test #'equal))
          (agent-workspace--crew-seen (make-hash-table :test #'equal))
          (older "{\"version\": 2, \"agents\": [{\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\"}],
 \"layout\": {\"minimap\": false, \"talk\": \"ask\", \"sources_off\": [[\"ci\", \"#all\"]]},
 \"settings\": {\"telegram\": {\"threads\": \"on-demand\"}, \"messages\": {\"x\": null}}}\n"))
      (cl-flet ((messages () (agent-workspace-test-saved--messages project))
                (layout (&optional text)
                  (cl-loop for key in (plist-get (agent-workspace-test-saved--as-is project text) :layout) by #'cddr
                           collect key))
                (again ()
                  (with-current-buffer (agent-workspace--issues-buffer project) (agent-workspace-quit))
                  (clrhash agent-workspace--talk)
                  (clrhash agent-workspace--sources-off)
                  (agent-workspace-open t)))
        (agent-workspace-test-saved--write project older)
        (agent-workspace-test-saved--write-project project older)
        (agent-workspace-open t)
        (should (eq (agent-workspace-talk-mode project) 'ask))
        (agent-workspace-crew-save project)
        (should (equal (messages) '(:talk "ask" :sources_off [["ci" "#all"]] :x :null)))
        (should (equal (layout) '(:view :activity :selected :open :minimap)))
        (should (equal (agent-workspace-test-saved--settings project) '(:telegram (:threads "on-demand"))))
        ;; Changed in the app.
        (with-current-buffer (agent-workspace--issues-buffer project) (agent-workspace-talk-cycle))
        (agent-workspace-inbox-source-toggle project "ci" "#all")
        (agent-workspace-inbox-source-toggle project "cal" "ada")
        (should (equal (messages) '(:talk "on" :sources_off [["cal" "ada"]] :x :null)))
        (again)
        (should (eq (agent-workspace-talk-mode project) 'on))
        (should (equal (agent-workspace-inbox-sources-off project) '(("cal" . "ada"))))
        ;; By hand, then gR.
        (agent-workspace-crew-save project)
        (agent-workspace-test-saved--write
         project (string-replace "\"talk\": \"on\", \"sources_off\": [[\"cal\", \"ada\"]]"
                                 "\"talk\": \"off\", \"sources_off\": []"
                                 (agent-workspace-test-saved--file project)))
        (with-current-buffer (agent-workspace--issues-buffer project) (agent-workspace-crew-reload))
        (should (eq (agent-workspace-talk-mode project) 'off))
        (should-not (agent-workspace-inbox-sources-off project))
        (agent-workspace-crew-save project)
        (should (equal (messages) '(:talk "off" :sources_off [] :x :null)))
        ;; Set as if a package's: the crew's own stays, written once.
        (agent-workspace-crew-setting-set project 'messages 'talk "on")
        (should (equal (messages) '(:talk "off" :sources_off [] :x :null)))
        ;; The project's, only once saved there.
        (should (equal (agent-workspace-test-saved--project-text project) older))
        (agent-workspace-crew-save-project project)
        (let ((text (agent-workspace-test-saved--project-text project)))
          (should (equal (agent-workspace-test-saved--messages project text) '(:talk "off" :sources_off [] :x :null)))
          (should (equal (layout text) '(:view :activity :minimap))))))))

(ert-deftest agent-workspace-saved/messages-moved-while-it-doesn-t-run ()
  "An older file written with its crew not running (a package's setting
set): its talk and sources_off moved from its layout to its settings'
messages, one there already kept, the rest as it was; nothing told but
the setting.  An agent made with no app: the saved ones kept."
  (agent-workspace-test-saved "messages-moved"
    (let* ((told nil)
           (agent-workspace-crew-setting-functions (list (lambda (_ package key) (push (list package key) told)))))
      (agent-workspace-test-saved--write project "{\"version\": 2, \"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}],
 \"layout\": {\"view\": \"stage\", \"talk\": \"ask\", \"sources_off\": [[\"ci\", \"#all\"]]},
 \"settings\": {\"messages\": {\"talk\": \"off\"}}}\n")
      (agent-workspace-crew-setting-set project 'telegram 'threads "on-demand")
      (should (equal (agent-workspace-test-saved--as-is project)
                     '(:version 2 :agents [(:name "ada" :role "builder")] :layout (:view "stage")
                       :settings (:messages (:talk "off" :sources_off [["ci" "#all"]])
                                  :telegram (:threads "on-demand")))))
      (should (equal told '((telegram threads))))
      (agent-workspace-create :role "builder" :name "ken")
      (should (equal (agent-workspace-test-saved--messages project) '(:talk "off" :sources_off [["ci" "#all"]]))))))

;; ====== THE PROJECT'S CREW ======

(defun agent-workspace-test-saved--project-path (project)
  "PROJECT's project crew file: .agent-workspace/crew.json."
  (expand-file-name ".agent-workspace/crew.json" project))

(defun agent-workspace-test-saved--write-project (project text)
  "PROJECT's .agent-workspace/crew.json now TEXT."
  (let ((file (agent-workspace-test-saved--project-path project)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert text))))

(defun agent-workspace-test-saved--project-text (project)
  "PROJECT's .agent-workspace/crew.json's text."
  (with-temp-buffer
    (insert-file-contents (agent-workspace-test-saved--project-path project))
    (buffer-string)))

(defun agent-workspace-test-saved--again (project)
  "PROJECT's app quit, then opened again: its agents' names, sorted.
This Emacs's favourites forgotten, crew.json's and the project file's read."
  (with-current-buffer (agent-workspace--issues-buffer project)
    (agent-workspace-quit))
  (should-not (agent-workspace-agents project))
  (clrhash agent-workspace--favourites)
  (clrhash agent-workspace--favourites-project)
  (cl-letf (((symbol-function 'agent-workspace--dispatch-soon) #'ignore)
            ((symbol-function 'agent-workspace--beads-watch-update) #'ignore))
    (agent-workspace-open t))
  (sort (mapcar #'agent-workspace-agent-name (agent-workspace-agents project)) #'string<))

(ert-deftest agent-workspace-saved/the-project-s-crew-alone ()
  "A project crew file (.agent-workspace/crew.json, committed) and no
crew.json, as in a fresh clone: its crew, its agents' names, roles,
colours, models, modes and loops, its favourites, its layout's view,
activity, minimap, talk and sources_off, its settings; what's a
machine's (an agent's asleep and panels, the monitors, removed, the
layout's selected and open) ignored, unsaid.  The app opened: its agents
start, each in a worktree made for it, their loops kept; its favourites
and layout applied.  crew.json written as the crew changes, the project
file left as it was."
  (agent-workspace-test-saved "project-alone"
    (agent-workspace-test-saved--write-project project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"lea\", \"role\": \"lead\", \"colour\": \"yellow\"},
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"cyan\", \"loop\": true, \"asleep\": true, \"panels\": [\"logs\"]},
  {\"name\": \"sam\", \"role\": \"investigator\", \"colour\": \"green\", \"model\": \"opus\", \"mode\": \"plan\"}
 ],
 \"favourites\": [\"sam\", \"ada\"],
 \"monitors\": {\"paused\": [\"stuck-on-issue\"]},
 \"removed\": [\"sam\"],
 \"layout\": {\"view\": \"stage\", \"activity\": \"folded\", \"selected\": \"sam\", \"open\": true, \"minimap\": false, \"talk\": \"ask\", \"sources_off\": [[\"ci\", \"#reviewer\"]]},
 \"settings\": {\"telegram\": {\"threads\": \"on-demand\"}}}
")
    (let ((text (agent-workspace-test-saved--project-text project)))
      (should (equal (agent-workspace-crew-read project)
                     '((:agents ((:name "lea" :role "lead" :colour "yellow")
                                 (:name "ada" :role "builder" :colour "cyan" :loop t)
                                 (:name "sam" :role "investigator" :colour "green" :model "opus" :mode "plan"))
                        :layout (:view stage :activity folded :minimap nil)
                        :messages (:talk ask :sources-off (("ci" . "#reviewer")))
                        :project-favourites ("sam" "ada")
                        :project-settings (:telegram (:threads "on-demand"))))))
      (should (equal (agent-workspace-crew-setting project 'telegram 'threads) "on-demand"))
      (should (equal (mapcar #'car (agent-workspace-crew-members project))
                     '("lea" "ada" "sam")))
      (setq started nil)
      (cl-letf (((symbol-function 'agent-workspace--dispatch-soon) #'ignore)
                ((symbol-function 'agent-workspace--beads-watch-update) #'ignore))
        (agent-workspace-open t)
        ;; ada loops, and loops wait for you here (`agent-workspace-loop'
        ;; nil): asleep, her loop on.
        (should (equal (sort (copy-sequence started) #'string<) '("lea" "sam")))
        (should (equal (mapcar (lambda (agent)
                                 (list (agent-workspace-agent-name agent) (agent-workspace-agent-role agent)
                                       (agent-workspace-agent-colour agent) (agent-workspace-agent-model agent)
                                       (agent-workspace-agent-mode agent) (agent-workspace-agent-loop agent)))
                               (agent-workspace-agents project))
                       '(("lea" "lead" "yellow" nil nil nil)
                         ("ada" "builder" "cyan" nil nil t)
                         ("sam" "investigator" "green" "opus" "plan" nil))))
        ;; No worktree yet: each made, as a new agent's is.
        (dolist (agent (agent-workspace-agents project))
          (should (file-exists-p (expand-file-name ".git" (agent-workspace-agent-worktree agent)))))
        (should (equal (mapcar #'agent-workspace-agent-name (agent-workspace--favourites project)) '("sam" "ada")))
        (should (eq (agent-workspace--favourites-saved project) :lead))
        (should-not (agent-workspace-minimap-shown-p project))
        (should (eq (agent-workspace--talk-switch project) 'ask))
        (should (equal (agent-workspace-inbox-sources-off project) '(("ci" . "#reviewer"))))
        (should-not (agent-workspace--monitors-paused project))
        (should-not (gethash (agent-workspace-agent "ada" project) agent-workspace--crew-panels)))
      (agent-workspace-recolour (agent-workspace-agent "lea" project) "blue")
      (let ((local (agent-workspace-test-saved--file project)))
        (dolist (name '("lea" "ada" "sam"))
          (should (string-search (format "{\"name\": \"%s\"" name) local)))
        (should (string-search "{\"name\": \"lea\", \"role\": \"lead\", \"colour\": \"blue\"}" local))
        ;; The project's favourites and settings: not copied there.
        (should-not (string-search "favourites" local))
        (should-not (agent-workspace-test-saved--settings project))
        (should-not (plist-member (agent-workspace-test-saved--as-is project) :removed)))
      (should (equal (agent-workspace-test-saved--project-text project) text)))))

(ert-deftest agent-workspace-saved/the-local-crew-over-the-project-s ()
  "crew.json over the project crew file: an agent crew.json has is
crew.json's, whole; one of the project's it lacks is added after; its
favourites once it has some (one marked here), else the project's; the
layout and the settings key by key, crew.json's first, a setting removed
there the project's again.  An agent added to the project file later
starts beside the others on a machine with a crew.json already."
  (agent-workspace-test-saved "project-under"
    (agent-workspace-test-saved--write-project project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\", \"loop\": true},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\"}
 ],
 \"favourites\": [\"ken\"],
 \"layout\": {\"talk\": \"ask\", \"minimap\": false},
 \"settings\": {\"telegram\": {\"threads\": \"per-agent\", \"pin\": true}, \"other\": {\"x\": 1}}}
")
    (agent-workspace-test-saved--write project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"reviewer\", \"colour\": \"cyan\", \"asleep\": true}
 ],
 \"layout\": {\"talk\": \"off\"},
 \"settings\": {\"telegram\": {\"threads\": \"on-demand\"}}}
")
    (let ((text (agent-workspace-test-saved--project-text project)))
      (should (equal (agent-workspace-crew-read project)
                     '((:agents ((:name "ada" :role "reviewer" :colour "cyan" :asleep t)
                                 (:name "ken" :role "builder" :colour "green"))
                        :layout (:minimap nil)
                        :messages (:talk off)
                        :project-favourites ("ken")
                        :settings (:telegram (:threads "on-demand"))
                        :project-settings (:telegram (:threads "per-agent" :pin t) :other (:x 1))))))
      (should (equal (agent-workspace-crew-setting project 'telegram 'threads) "on-demand"))
      (should (eq (agent-workspace-crew-setting project 'telegram 'pin) t))
      (should (equal (agent-workspace-crew-setting project 'other 'x) 1))
      (setq started nil)
      (agent-workspace-open t)
      (should (equal started '("ken")))
      (let ((ada (agent-workspace-agent "ada" project))
            (ken (agent-workspace-agent "ken" project)))
        (should (equal (list (agent-workspace-agent-role ada) (agent-workspace-agent-colour ada)
                             (agent-workspace-agent-state ada) (agent-workspace-agent-loop ada))
                       '("reviewer" "cyan" asleep nil)))
        (should (equal (agent-workspace--favourites project) (list ken)))
        (should (eq (agent-workspace--talk-switch project) 'off))
        (should-not (agent-workspace-minimap-shown-p project))
        ;; Marked here: crew.json's from then on, the project's first.
        (agent-workspace--favourite-set ada t)
        (should (equal (agent-workspace--favourites project) (list ken ada)))
        (should (string-search "\"favourites\": [\"ken\", \"ada\"]" (agent-workspace-test-saved--file project))))
      (should (equal (agent-workspace-test-saved--settings project) '(:telegram (:threads "on-demand"))))
      (agent-workspace-crew-setting-remove project 'telegram 'threads)
      (should (equal (agent-workspace-crew-setting project 'telegram 'threads) "per-agent"))
      (should-not (agent-workspace-test-saved--settings project))
      (should (equal (agent-workspace-test-saved--project-text project) text))
      ;; sam added to the project file later, committed, pulled here.
      (agent-workspace-test-saved--write-project
       project (replace-regexp-in-string
                "\n ],\n \"favourites\""
                ",\n  {\"name\": \"sam\", \"role\": \"investigator\", \"colour\": \"magenta\"}\n ],\n \"favourites\""
                text))
      (should (equal (agent-workspace-test-saved--again project) '("ada" "ken" "sam")))
      (should (equal (agent-workspace-agent-colour (agent-workspace-agent "sam" project)) "magenta"))
      (should (equal (mapcar #'agent-workspace-agent-name (agent-workspace--favourites project)) '("ken" "ada"))))))

(ert-deftest agent-workspace-saved/a-pin-kept ()
  "An agent pinned: in crew.json, pinned as its crew opens again; unpinned,
no word of it.  Unpinned by hand (gR), it is."
  (agent-workspace-test-saved "pin"
    (agent-workspace-open t)
    (let ((ada (agent-workspace-create :role "builder" :name "ada")))
      (agent-workspace-pin ada t)
      (should (string-search "\"pinned\": true" (agent-workspace-test-saved--file project)))
      (agent-workspace-test-saved--again project)
      (should-not (eq (agent-workspace-agent "ada" project) ada))
      (setq ada (agent-workspace-agent "ada" project))
      (should (agent-workspace-pinned-p ada))
      (agent-workspace-crew-save project)
      (agent-workspace-test-saved--write
       project (string-replace "\"pinned\": true" "\"pinned\": false" (agent-workspace-test-saved--file project)))
      (with-current-buffer (agent-workspace--issues-buffer project) (agent-workspace-crew-reload))
      (should-not (agent-workspace-pinned-p ada))
      (agent-workspace-crew-save project)
      (should-not (string-search "pinned" (agent-workspace-test-saved--file project))))))

(ert-deftest agent-workspace-saved/a-hold-kept ()
  "A worker held: in crew.json with the role it had, held as its crew opens
again, its line saying that role; released, no word of it; by hand (gR), it
follows the file.  Never in the project's crew file, nor read from it."
  (agent-workspace-test-saved "hold"
    (agent-workspace-open t)
    (let ((ada (agent-workspace-create :worker t :name "ada"))
          (held (lambda () (agent-workspace-on-hold-p (agent-workspace-agent "ada" project)))))
      (agent-workspace--hold-set ada t "builder")
      (agent-workspace-crew-save project)
      (let ((text (agent-workspace-test-saved--file project)))
        (should (string-search "\"hold\": true" text))
        (should (string-search "\"hold_role\": \"builder\"" text)))
      (should-not (string-search "hold" (agent-workspace--crew-project-text project)))
      (agent-workspace-test-saved--again project)
      (should-not (eq (agent-workspace-agent "ada" project) ada))
      (setq ada (agent-workspace-agent "ada" project))
      (should (funcall held))
      (should-not (agent-workspace-agent-role ada))
      (should (equal (agent-workspace--shown-role-text ada) "builder"))
      (agent-workspace-crew-save project)
      (should (string-search "\"hold_role\": \"builder\"" (agent-workspace-test-saved--file project)))
      (agent-workspace-test-saved--write
       project (string-replace "\"hold\": true" "\"hold\": false" (agent-workspace-test-saved--file project)))
      (with-current-buffer (agent-workspace--issues-buffer project) (agent-workspace-crew-reload))
      (should-not (funcall held))
      (agent-workspace-crew-save project)
      (should-not (string-search "hold" (agent-workspace-test-saved--file project))))))

(ert-deftest agent-workspace-saved/a-hold-in-the-project-s-crew-ignored ()
  "A hold is this machine's: one in the project crew file holds nobody."
  (agent-workspace-test-saved "project-hold"
    (agent-workspace-test-saved--write-project
     project "{\"version\": 2, \"agents\": [
  {\"name\": \"ada\", \"worker\": true, \"colour\": \"blue\", \"hold\": true, \"hold_role\": \"builder\"}]}\n")
    (agent-workspace-open t)
    (should (agent-workspace-worker-p (agent-workspace-agent "ada" project)))
    (should-not (agent-workspace-on-hold-p (agent-workspace-agent "ada" project)))))

(ert-deftest agent-workspace-saved/a-pin-in-the-project-s-crew ()
  "An agent the project crew file pins is pinned in a fresh clone, and on a
machine whose crew.json has it and says nothing of a pin.  Unpinned here:
crew.json says so, over the project's, once its crew opens again too.
Saved as the project's crew: its pins, an unpinned one's gone."
  (agent-workspace-test-saved "project-pin"
    (let ((ours "{\"version\": 2, \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\", \"pinned\": true},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\"}]}\n")
          (pinned (lambda ()
                    (mapcar #'agent-workspace-agent-name
                            (seq-filter #'agent-workspace-pinned-p (agent-workspace-agents project))))))
      (agent-workspace-test-saved--write-project project ours)
      (agent-workspace-open t)
      (should (equal (funcall pinned) '("ada")))
      (agent-workspace-test-saved--write
       project "{\"agents\": [{\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"cyan\"}]}\n")
      (agent-workspace-test-saved--again project)
      (should (equal (funcall pinned) '("ada")))
      (agent-workspace-pin (agent-workspace-agent "ada" project) nil)
      (should (string-search "\"pinned\": false" (agent-workspace-test-saved--file project)))
      (agent-workspace-test-saved--again project)
      (should-not (funcall pinned))
      ;; Still said by one not running, kept beside one made without its app.
      (should (plist-member (agent-workspace--crew-entry-read '(:name "ada" :role "builder" :pinned nil)) :pinned))
      (should (eq (plist-get (agent-workspace--crew-kept-entry '(:name "ada" :pinned nil)) :pinned) :false))
      (agent-workspace-pin (agent-workspace-agent "ken" project) t)
      (agent-workspace-crew-save-project project)
      (should (equal (mapcar (lambda (entry) (list (plist-get entry :name) (plist-member entry :pinned)))
                             (agent-workspace--crew-project-agents project))
                     '(("ada" nil) ("ken" (:pinned t))))))))

(ert-deftest agent-workspace-saved/the-project-file-s-problems ()
  "A problem of the project crew file is said with its path, the rest read:
an unknown key, a wrong agent left out.  One that isn't a crew: said,
crew.json's crew alone.  crew.json that isn't a crew: nothing, whatever
the project's says."
  (agent-workspace-test-saved "project-problems"
    (agent-workspace-test-saved--write-project project "{\"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\"},
  {\"name\": \"bob\"}
 ],
 \"crew\": 1}
")
    (should (equal (agent-workspace-crew-read project)
                   '((:agents ((:name "ada" :role "builder")) :layout nil)
                     ".agent-workspace/crew.json: unknown key \"crew\": ignored"
                     ".agent-workspace/crew.json: agent 2 (bob): no role: left out")))
    (agent-workspace-test-saved--write project "{\"agents\": [{\"name\": \"ken\", \"role\": \"builder\"}]}\n")
    (agent-workspace-test-saved--write-project project "{\"agents\": [}\n")
    (should (equal (agent-workspace-crew-read project)
                   '((:agents ((:name "ken" :role "builder")) :layout nil)
                     ".agent-workspace/crew.json: not a crew: not JSON (line 1)")))
    (agent-workspace-test-saved--write project "[]\n")
    (agent-workspace-test-saved--write-project project "{\"agents\": [{\"name\": \"ada\", \"role\": \"builder\"}]}\n")
    (should (equal (agent-workspace-crew-read project)
                   '(nil "crew.json: not a crew: not a JSON object")))))

(ert-deftest agent-workspace-saved/a-project-agent-forgotten-stays-gone ()
  "An agent of the project crew file forgotten: its name in crew.json's
removed, the project file as it was; opened again, it isn't started.
One renamed: its old name removed, a favourite of the project's still one,
marked here.  One not of the project's forgotten: not in removed.  An agent made with a removed name: off the list again,
crew.json's own."
  (agent-workspace-test-saved "project-forgotten"
    (agent-workspace-test-saved--write-project project "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\"},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\"},
  {\"name\": \"tim\", \"role\": \"builder\", \"colour\": \"cyan\"}
 ],
 \"favourites\": [\"tim\"]}
")
    (let ((text (agent-workspace-test-saved--project-text project)))
      (cl-flet ((removed () (plist-get (agent-workspace-test-saved--as-is project) :removed)))
        (agent-workspace-open t)
        (should (equal (sort (mapcar #'agent-workspace-agent-name (agent-workspace-agents project)) #'string<)
                       '("ada" "ken" "tim")))
        (agent-workspace-create :role "investigator" :name "sam")
        (agent-workspace-forget (agent-workspace-agent "ken" project) 'keep)
        (agent-workspace-forget (agent-workspace-agent "sam" project) 'keep)
        (should (equal (removed) ["ken"]))
        (should (string-search "\"agents\": [\n    {\n      \"name\": \"ada\""
                               (with-temp-buffer (insert-file-contents (agent-workspace-test-saved--path project))
                                                 (buffer-string))))
        (should (eq (agent-workspace--favourites-saved project) :lead))
        (agent-workspace-rename (agent-workspace-agent "tim" project) "bob")
        (should (equal (removed) ["ken" "tim"]))
        (should (equal (agent-workspace--favourites-saved project) '("bob")))
        (should (equal (agent-workspace-test-saved--project-text project) text))
        (should (equal (agent-workspace-test-saved--again project) '("ada" "bob")))
        (should (equal (removed) ["ken" "tim"]))
        (should-not (agent-workspace-crew-saved project))
        (agent-workspace-create :role "reviewer" :name "ken")
        (should (equal (removed) ["tim"]))
        (should (equal (agent-workspace-test-saved--again project) '("ada" "bob" "ken")))
        (should (equal (agent-workspace-agent-role (agent-workspace-agent "ken" project)) "reviewer"))
        (should (equal (agent-workspace-test-saved--project-text project) text))))))

(ert-deftest agent-workspace-saved/saved-as-the-project-s-crew ()
  "Saved as the project's crew (`agent-workspace-crew-save-project'): the
crew as it is in .agent-workspace/crew.json, as jq prints it, only the
project's keys: each agent's name, role, colour, model, mode and loop,
never its asleep or panels; the favourites marked; the layout without
selected and open; the settings, crew.json's over the project file's; no
monitors, no removed (emptied: none of them is in it now).  Said and
returned; again, unchanged.  crew.json keeps what's this machine's.  No
crew running: refused."
  (agent-workspace-test-saved "save-project"
    (let ((messages nil)
          (agent-workspace--monitors-paused (make-hash-table :test #'equal)))
      (cl-letf (((symbol-function 'message)
                 (lambda (format &rest args) (when format (push (apply #'format format args) messages)))))
        (should-error (agent-workspace-crew-save-project project) :type 'user-error)
        (agent-workspace-test-saved--write-project project "{\"version\": 2,
 \"agents\": [{\"name\": \"tim\", \"role\": \"builder\", \"colour\": \"cyan\"}],
 \"settings\": {\"telegram\": {\"threads\": \"per-agent\", \"pin\": true}}}
")
        (let ((app (agent-workspace-open t)))
          (agent-workspace-forget (agent-workspace-agent "tim" project) 'keep)
          (should (equal (agent-workspace--crew-removed project) '("tim")))
          (let ((lea (agent-workspace-create :role "lead" :name "lea" :colour "yellow"))
                (ada (agent-workspace-create :role "builder" :name "ada" :colour "blue" :model "opus" :mode "plan"))
                (ken (agent-workspace-create :role "builder" :name "ken" :colour "green")))
            (ignore lea)
            (setf (agent-workspace-agent-loop ada) t)
            (agent-workspace--changed ada 'loop)
            (agent-workspace-sleep ken)
            (puthash ken '("logs") agent-workspace--crew-panels)
            (puthash project '("stuck-on-issue") agent-workspace--monitors-paused)
            (agent-workspace--favourite-set ken t)
            (agent-workspace-crew-setting-set project 'telegram 'threads "on-demand")
            (setf (agent-workspace--app-selected app) ken
                  (agent-workspace--app-open app) ken)
            (agent-workspace-crew-save project)
            (let ((local (agent-workspace-test-saved--as-is project)))
              (should (equal (plist-get local :removed) ["tim"]))
              (should (equal (plist-get local :monitors) '(:paused ["stuck-on-issue"])))
              (should (seq-find (lambda (entry) (plist-get entry :panels)) (plist-get local :agents))))
            (setq messages nil)
            (let* ((saved (agent-workspace-crew-save-project project))
                   (text (agent-workspace-test-saved--project-text project))
                   (data (agent-workspace-test-saved--as-is project text)))
              (should (equal saved (list :file (agent-workspace-test-saved--project-path project)
                                         :agents '("ada" "ken" "lea")
                                         :keys '("agents" "favourites" "layout" "settings")
                                         :changed t)))
              (should (equal (car messages)
                             "Saved as the project's crew in .agent-workspace/crew.json: 3 agents (ada, ken, lea), favourites, layout, settings; commit it"))
              (should (string-prefix-p "{\n  \"version\": 2,\n  \"agents\": [\n    {\n      \"name\": \"ada\",\n" text))
              (should (string-suffix-p "\n}\n" text))
              (should (equal (agent-workspace-test-saved--compact text) "{\"version\": 2,
 \"agents\": [
  {\"name\": \"ada\", \"role\": \"builder\", \"colour\": \"blue\", \"model\": \"opus\", \"mode\": \"plan\", \"loop\": true},
  {\"name\": \"ken\", \"role\": \"builder\", \"colour\": \"green\"},
  {\"name\": \"lea\", \"role\": \"lead\", \"colour\": \"yellow\"}
 ],
 \"favourites\": [\"lea\", \"ken\"],
 \"layout\": {\"view\": \"stage\", \"activity\": \"folded\", \"minimap\": true},
 \"settings\": {\"messages\": {\"talk\": \"on\", \"sources_off\": []}, \"telegram\": {\"threads\": \"on-demand\", \"pin\": true}}}
"))
              (should (equal (cl-loop for key in data by #'cddr collect key)
                             '(:version :agents :favourites :layout :settings)))
              ;; removed emptied, the rest of crew.json this machine's still.
              (let ((local (agent-workspace-test-saved--as-is project)))
                (should-not (plist-member local :removed))
                (should (plist-get local :monitors))
                (should (string-search "\"asleep\": true" (agent-workspace-test-saved--file project))))
              ;; Again: nothing changed.
              (should (equal (plist-get (agent-workspace-crew-save-project project) :changed) nil))
              (should (equal (car messages)
                             ".agent-workspace/crew.json holds the crew as it is already: nothing to commit"))
              (should (equal (agent-workspace-test-saved--project-text project) text))
              ;; A crew opened from it alone, elsewhere: as it was saved.
              (delete-file (agent-workspace-test-saved--path project))
              (should (equal (mapcar (lambda (entry) (plist-get entry :name))
                                     (plist-get (car (agent-workspace-crew-read project t)) :agents))
                             '("ada" "ken" "lea"))))))))))

(ert-deftest agent-workspace-saved/saved-from-the-shell ()
  "bin/agent-workspace crew-save: the crew saved as the project's, what was
written replied; from an agent's shell, only a lead's; no crew running,
refused."
  (agent-workspace-test-saved "save-project-shell"
    (let ((reply (agent-workspace-test-saved--request "crew-save" "{}")))
      (should-not (plist-get reply :ok))
      (should (string-prefix-p "No crew runs in " (plist-get reply :error))))
    (agent-workspace-create :role "builder" :name "ada" :colour "blue")
    (agent-workspace-create :role "lead" :name "lea" :colour "yellow")
    (let ((reply (agent-workspace-test-saved--request "crew-save" "{\"agent\": \"ada\"}")))
      (should-not (plist-get reply :ok))
      (should (equal (plist-get reply :error) "only a lead runs the crew: ada's role, builder, doesn't lead")))
    (should-not (file-exists-p (agent-workspace-test-saved--project-path project)))
    (let ((reply (agent-workspace-test-saved--request "crew-save" "{\"agent\": \"lea\"}")))
      (should (equal reply (list :ok t :file (agent-workspace-test-saved--project-path project)
                                 :agents ["ada" "lea"] :keys ["agents" "layout" "settings"] :changed t))))
    (should (equal (plist-get (agent-workspace-test-saved--request "crew-save" "{}") :changed) nil))))

;; ====== WITHOUT THE STARTERS ======

(defconst agent-workspace-test-saved--starters-off "\"settings\": {\"starters\": {\"enabled\": false}}"
  "A crew file's settings that turn the starters off.")

(defun agent-workspace-test-saved--role (project name)
  "PROJECT's own role NAME, written."
  (let ((file (expand-file-name (format ".agent-workspace/roles/%s.md" name) project)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert "---\ndescription: ours\n---\nDo it.\n"))))

(defun agent-workspace-test-saved--reload (project)
  "PROJECT's crew files read again (gR), every question answered yes."
  (cl-letf (((symbol-function 'y-or-n-p) #'always))
    (with-current-buffer (agent-workspace--issues-buffer project)
      (agent-workspace-crew-reload))))

(ert-deftest agent-workspace-saved/the-starters-off ()
  "A project whose settings turn the starters off has its own roles and
crews alone, another has the starters still, and a starter can be copied
into it; the setting gone and read again (gR), they're back, an agent of
one added with it started.  true, or no setting: as without it."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-saved "starters-off"
      (let ((other (agent-workspace-test-saved--project "starters-on"))
            (crew (expand-file-name ".agent-workspace/crews/ours.md" project)))
        (cl-flet ((roles (project) (mapcar #'car (agent-workspace-roles project)))
                  (crews (project) (mapcar #'car (agent-workspace-crew-specs project))))
          (agent-workspace-test-saved--role project "mine")
          (make-directory (file-name-directory crew) t)
          (with-temp-file crew (insert "---\ndescription: ours\nagents: mine\n---\n"))
          (agent-workspace-test-saved--write-project
           project (format "{\"agents\": [{\"name\": \"ada\", \"role\": \"mine\"}], %s}"
                           agent-workspace-test-saved--starters-off))
          (should-not (agent-workspace-test-warned (lambda () (agent-workspace-open t))))
          (should (equal (roles project) '("mine")))
          (should (equal (crews project) '("ours")))
          (should (equal (roles other) '("builder" "investigator" "reviewer" "scribe")))
          (should (equal (crews other) '("pair" "review")))
          (should (equal (mapcar #'car (agent-workspace--copy-role-sources project 'project))
                         '("builder" "investigator" "reviewer" "scribe")))
          (should (equal (mapcar #'car (agent-workspace--copy-role-sources project 'local))
                         '("builder" "investigator" "reviewer" "scribe" "mine")))
          (agent-workspace-copy-role "scribe" project)
          (should (equal (roles project) '("mine" "scribe")))
          (agent-workspace-test-saved--write-project
           project "{\"agents\": [{\"name\": \"ada\", \"role\": \"mine\"}, {\"name\": \"ken\", \"role\": \"builder\"}]}")
          (agent-workspace-test-saved--reload project)
          (should (equal (sort (roles project) #'string<) '("builder" "investigator" "mine" "reviewer" "scribe")))
          (should (equal (sort (crews project) #'string<) '("ours" "pair" "review")))
          ;; Not stuck, its role gone.
          (should (agent-workspace-test-wait-for
                   (lambda () (eq (agent-workspace-agent-state (agent-workspace-agent "ken" project)) 'desk))))
          ;; Off again, then yours over the project's.
          (agent-workspace-crew-setting-set project 'starters 'enabled nil)
          (should (equal (sort (roles project) #'string<) '("mine" "scribe")))
          (agent-workspace-crew-setting-set project 'starters 'enabled t)
          (should (member "builder" (roles project))))))))

(ert-deftest agent-workspace-saved/the-starters-off-and-no-role ()
  "The starters off and no role in the project: a warning naming the file
that turns them off and what to do, as the crew opens, on gR and on c;
where only a role can be picked, that refused.  None with a role."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-saved "starters-off-no-role"
      (cl-flet ((says (file function)
                  (let ((lines (agent-workspace-test-warned function)))
                    (should (= (length lines) 1))
                    (should (string-search (concat "): " file ": its settings turn the starters off") (car lines)))
                    (should (string-search "M-x agent-workspace-copy-role" (car lines)))
                    (should (string-search "\"starters\": {\"enabled\": true}" (car lines)))))
                (pick ()
                  (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "Worker")))
                    (should (eq (agent-workspace-read-role-or-crew project) 'worker)))))
        (agent-workspace-test-saved--write-project
         project (format "{\"agents\": [], %s}" agent-workspace-test-saved--starters-off))
        (says ".agent-workspace/crew.json" (lambda () (agent-workspace-open t)))
        (says ".agent-workspace/crew.json" (lambda () (agent-workspace-test-saved--reload project)))
        (says ".agent-workspace/crew.json" #'pick)
        (should-error (agent-workspace-read-role project) :type 'user-error)
        ;; Yours wins, so it's the one to change.
        (agent-workspace-crew-setting-set project 'starters 'enabled nil)
        (says "crew.json" #'pick)
        (agent-workspace-test-saved--role project "mine")
        (should-not (agent-workspace-test-warned #'pick))))))

(ert-deftest agent-workspace-saved/the-settings-read-without-the-agents ()
  "The settings first asked for, by a role an agent's mode is checked
against: read without the agents, which would ask for them again, without
end.  A crew.json that isn't a crew: no settings, whatever the project's
says, as its crew."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-saved "settings-first"
      (agent-workspace-test-saved--role project "mine")
      (agent-workspace-test-saved--write-project
       project (format "{\"agents\": [{\"name\": \"ada\", \"role\": \"mine\", \"mode\": \"plan\"}], %s}"
                       agent-workspace-test-saved--starters-off))
      (should (equal (mapcar #'car (agent-workspace-roles project)) '("mine")))
      (cl-flet ((forget ()
                  (clrhash agent-workspace--crew-settings)
                  (clrhash agent-workspace--crew-project-settings)))
        (forget)
        (agent-workspace-test-saved--write project "{\"agents\": 3}")
        (should-not (agent-workspace--crew-settings-all project))
        (delete-file (agent-workspace-test-saved--path project))
        (forget)
        (agent-workspace-open t)
        (should (equal (agent-workspace-agent-mode (agent-workspace-agent "ada" project)) "plan"))))))

(ert-deftest agent-workspace-saved/the-project-s-starters-left-as-they-are ()
  "Saving the crew as the project's: whether its file turns the starters off
is as it is there, an edit not read yet too, yours never in it."
  (agent-workspace-test-saved "save-project-starters"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-crew-setting-set project 'starters 'enabled t)
    (agent-workspace-test-saved--write-project project (format "{\"agents\": [], %s}" agent-workspace-test-saved--starters-off))
    (agent-workspace-crew-save-project project)
    (should (equal (agent-workspace-test-saved--settings project (agent-workspace-test-saved--project-text project))
                   '(:starters (:enabled :false))))))

(provide 'agent-workspace-saved-tests)

;;; agent-workspace-saved-tests.el ends here
