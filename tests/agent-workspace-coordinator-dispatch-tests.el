;;; agent-workspace-coordinator-dispatch-tests.el --- Tests for Agent workspace: issues given out  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-coordinator-dispatch.el: an agent whose loop is on, once
;; free, is given the next ready issue of its role by the coordinator (claimed
;; as the agent, a fresh session for each), or naps and says so once, waking
;; when one comes; one look at the ready issues serves every free agent; two
;; looping agents never take the same issue; one stops after failures in a row;
;; a new agent of a role with labels loops from the start, and a crew started
;; again brings a looping agent back awake (with `agent-workspace-loop' nil:
;; neither, a looping one back asleep). Stand-in agents
;; (tests/stand-in.el: "Work on ID: close..." closes it with
;; bd, "Work on ID: fail..." fails, else holds) on throwaway git repositories
;; whose issues the stand-in bd keeps (tests/stand-in-bd.pl: answered at
;; once); a few on the real bd, end to end (taking issues, two never taking
;; the same one, a slow bd; skipped without bd). Batch Emacs gets no
;; file-notify events: a change to .beads is the watch's callback, called.

;;; Code:

(require 'agent-workspace-test-helper)
(require 'agent-workspace-coordinator-dispatch-helper)

(defvar agent-workspace--background-ps)
(defvar agent-workspace-starter-monitors-directory)

;; ====== ITS WORDS, ITS LOOK ======

(ert-deftest agent-workspace-coordinator-dispatch/its-bar-and-its-key ()
  "↻ on its line while it loops, ☾ napping; L in the app's keys, in its
session's after SPC m w too."
  (let ((agent (agent-workspace--make-agent :name "ada" :role "builder" :colour "blue" :state 'desk
                                            :project "/tmp/awl-project/")))
    (should-not (string-search "↻" (agent-workspace-line agent 120)))
    (setf (agent-workspace-agent-loop agent) t)
    (should (string-search "ada ↻" (agent-workspace-line agent 120)))
    (should (string-search "ada ↻" (agent-workspace-line agent 80 nil t)))
    (setf (agent-workspace-agent-state agent) 'nap)
    (should (string-search "☾ napping: nothing to do" (agent-workspace-line agent 120))))
  (should (equal (assoc "L" agent-workspace-app-keys) '("L" . agent-workspace-loop-here)))
  (dolist (map (list agent-workspace-bar-mode-map agent-workspace-issues-mode-map agent-workspace-session-map))
    (should (eq (lookup-key map "L") #'agent-workspace-loop-here)))
  (should (commandp #'agent-workspace-loop-here)))

(ert-deftest agent-workspace-coordinator-dispatch/only-with-labels-and-beads ()
  "An agent with a role of its own takes no issue by itself, whatever the role,
nor does a worker of a project without Beads: its loop refused, saying why,
and how to make a worker.  Turned on and off, said in the room; off, a napping
worker is at the desk."
  (agent-workspace-test-with-reset
    (let* ((agent-workspace--crews (make-hash-table :test #'equal))
           (project (agent-workspace-test-dispatch--project "refused" 'none))
           (scribe (agent-workspace--make-agent :name "sam" :role "scribe" :state 'desk :project project))
           (rex (agent-workspace--make-agent :name "rex" :role "reviewer" :state 'desk :project project))
           (builder (agent-workspace--make-agent :name "ada" :state 'nap :project project)))
      (agent-workspace--worker-set builder t)
      (puthash project (list scribe rex builder) agent-workspace--crews)
      (should (equal (cadr (should-error (agent-workspace-loop-set scribe t) :type 'user-error))
                     "sam has a role of its own, scribe, so it gets only what you give it: for one that takes the ready issues, make a worker (c, then worker; agent-workspace new --worker)"))
      (should (string-prefix-p "rex has a role of its own, reviewer, "
                               (cadr (should-error (agent-workspace-loop-set rex t) :type 'user-error))))
      (should-not (or (agent-workspace-agent-loop scribe) (agent-workspace-agent-loop rex)))
      (should (string-match-p "refused doesn.t track its issues with Beads"
                              (cadr (should-error (agent-workspace-loop-set builder t) :type 'user-error))))
      (should-not (agent-workspace-agent-loop builder))
      ;; Off, it's said; napping, it's at the desk.
      (setf (agent-workspace-agent-loop builder) t)
      (let ((changes nil))
        (let ((agent-workspace-change-functions (list (lambda (agent what) (push (cons agent what) changes)))))
          (should-not (agent-workspace-loop-set builder nil)))
        (should (member (cons builder 'loop) changes)))
      (should (eq (agent-workspace-agent-state builder) 'desk))
      (should (equal (agent-workspace-test-dispatch--room project "ada") '(("note" . "stopped looping")))))))

;; ====== TAKING THE NEXT ======

(ert-deftest agent-workspace-coordinator-dispatch/works-through-the-ready-issues-then-naps ()
  "A worker looping takes the ready issues one after the other, P1 first, each
claimed as itself and given in a fresh session of its role's, closes them; none left, it naps, said once, and
notified once. A look that finds nothing says nothing. A new issue: it
wakes, takes it, and naps again."
  (agent-workspace-test-dispatch--with-crew "three" :real-bd
    (let* ((one (agent-workspace-test-dispatch--issue project "close: one" "build" 2))
           (two (agent-workspace-test-dispatch--issue project "close: two" "build" 1))
           (three (agent-workspace-test-dispatch--issue project "close: three" "build" 2))
           (words (agent-workspace-test-dispatch--issue project "close: nobody's" "words" 0))
           (epic (agent-workspace-test-dispatch--issue project "close: an epic" "build" 0 "epic"))
           (naps nil)
           (agent-workspace-nap-functions (list (lambda (agent) (push agent naps))))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (root (agent-workspace-agent-project ada)))
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-dispatch--all-in (list ada) 'nap 90)
      (dolist (id (list one two three))
        (should (equal (agent-workspace-test-dispatch--status project id) "closed")))
      ;; Not one of no role's, not an epic.
      (should (equal (agent-workspace-test-dispatch--status project words) "open"))
      (should (equal (agent-workspace-test-dispatch--status project epic) "open"))
      ;; P1 first; a session each.
      (let ((sessions (agent-workspace-test-dispatch--sessions "ada")))
        ;; Its first has no issue.
        (should (= (length sessions) 4))
        (should-not (car sessions))
        (should (equal (cadr sessions) (list (format "Work on %s: close: two" two))))
        (should (equal (sort (mapcar #'car (cddr sessions)) #'string<)
                       (sort (list (format "Work on %s: close: one" one) (format "Work on %s: close: three" three))
                             #'string<))))
      ;; Said in the room, the nap once; notified once.
      (let ((room (agent-workspace-test-dispatch--room project "ada")))
        (should (member '("note" . "↻ loops: once free, it's given the next ready issue, of any role") room))
        (should (member (cons "issue" (format "took %s: close: two" two)) room))
        (should (= (seq-count (lambda (entry) (string-prefix-p "took " (cdr entry))) room) 3)))
      (should (= (agent-workspace-test-dispatch--naps project "ada") 1))
      (should (equal naps (list ada)))
      (should-not (agent-workspace-agent-issue ada))
      (should (equal (agent-workspace-state-text ada) "napping: nothing to do"))
      ;; A look finding nothing: nothing said.
      (agent-workspace--dispatch-look-all root)
      (agent-workspace-test-dispatch--quiet ada)
      (should (eq (agent-workspace-agent-state ada) 'nap))
      (should (= (agent-workspace-test-dispatch--naps project "ada") 1))
      (should (= (length naps) 1))
      ;; A new one: its .beads changed, it wakes and takes it.
      (let ((four (agent-workspace-test-dispatch--issue project "close: four" "build" 2)))
        (agent-workspace--beads-changed root)
        (should (equal (agent-workspace-test-dispatch--closed project four) "closed"))
        (should (member (cons "issue" (format "woke up, took %s: close: four" four))
                        (agent-workspace-test-dispatch--room project "ada")))
        (agent-workspace-test-dispatch--all-in (list ada) 'nap)
        (should (= (length (agent-workspace-test-dispatch--sessions "ada")) 5))
        (should (= (agent-workspace-test-dispatch--naps project "ada") 2))
        (should (= (length naps) 2))))))

(ert-deftest agent-workspace-coordinator-dispatch/two-never-take-the-same-issue ()
  "Two looping workers on five ready issues, of two roles: each issue claimed by one of
them only, all closed; then one issue for both, napping: one takes it, the
other naps on, saying nothing."
  (agent-workspace-test-dispatch--with-crew "two" :real-bd
    (let* ((ids (mapcar (lambda (n) (agent-workspace-test-dispatch--issue project (format "close: %d" n) (if (cl-oddp n) "build" "review") 2))
                        '(1 2 3 4 5)))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (ken (agent-workspace-test-dispatch--create "ken"))
           (root (agent-workspace-agent-project ada)))
      (agent-workspace-loop-set ada t)
      (agent-workspace-loop-set ken t)
      ;; Closed first: one naps meanwhile, a build waiting for the other's to
      ;; end (the pool's last place), and still does as it's given it.
      (dolist (id ids)
        (should (equal (agent-workspace-test-dispatch--closed project id) "closed")))
      (agent-workspace-test-dispatch--all-in (list ada ken) 'nap 120)
      (let ((ada-took (agent-workspace-test-dispatch--prompts "ada"))
            (ken-took (agent-workspace-test-dispatch--prompts "ken")))
        (should (= (+ (length ada-took) (length ken-took)) 5))
        (should-not (seq-intersection ada-took ken-took))
        (should (equal (sort (append ada-took ken-took) #'string<)
                       (sort (mapcar (lambda (id) (format "Work on %s: close: %s" id (1+ (cl-position id ids)))) ids)
                             #'string<))))
      ;; One for both at once.
      (let ((naps (+ (agent-workspace-test-dispatch--naps project "ada") (agent-workspace-test-dispatch--naps project "ken")))
            (six (agent-workspace-test-dispatch--issue project "close: 6" "build" 2))
            (before (+ (length (agent-workspace-test-dispatch--prompts "ada")) (length (agent-workspace-test-dispatch--prompts "ken")))))
        (agent-workspace--beads-changed root)
        (should (equal (agent-workspace-test-dispatch--closed project six) "closed"))
        (agent-workspace-test-dispatch--all-in (list ada ken) 'nap)
        (agent-workspace-test-dispatch--quiet ada)
        (agent-workspace-test-dispatch--quiet ken)
        (should (= (+ (length (agent-workspace-test-dispatch--prompts "ada")) (length (agent-workspace-test-dispatch--prompts "ken"))) (1+ before)))
        ;; The one that took it napped again, said; the other said nothing.
        (should (= (+ (agent-workspace-test-dispatch--naps project "ada") (agent-workspace-test-dispatch--naps project "ken"))
                   (1+ naps)))))))

(ert-deftest agent-workspace-coordinator-dispatch/a-turn-with-its-issue-in-progress-waits ()
  "A turn that ended with its issue still in progress: done, for you to
look, no next issue. Its issue closed (by it, or you): it's free, and takes
the next."
  (agent-workspace-test-dispatch--with-crew "waits"
    (let* ((held (agent-workspace-test-dispatch--issue project "hold: the lexer" "build" 1))
           (next (agent-workspace-test-dispatch--issue project "close: the parser" "build" 2))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (root (agent-workspace-agent-project ada)))
      (agent-workspace-loop-set ada t)
      (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state ada) 'working))))
      (should (equal (agent-workspace-agent-issue ada) held))
      (agent-workspace-interrupt ada)
      (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state ada) 'desk))))
      (agent-workspace-test-dispatch--quiet ada)
      (agent-workspace--dispatch-look-all root)
      (agent-workspace-test-dispatch--quiet ada)
      (should (eq (agent-workspace-agent-state ada) 'desk))
      (should (equal (agent-workspace-test-dispatch--prompts "ada") (list (format "Work on %s: hold: the lexer" held))))
      (should (equal (agent-workspace-test-dispatch--status project next) "open"))
      ;; Closed (as it would, as itself): it takes the next.
      (let ((default-directory project)
            (process-environment (cons "BEADS_ACTOR=ada" process-environment)))
        (agent-workspace-test-dispatch--run "bd" "close" held))
      (agent-workspace--beads-changed root)
      (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-test-dispatch--status project next) "closed"))))
      (should (equal (nth 2 (agent-workspace-test-dispatch--sessions "ada")) (list (format "Work on %s: close: the parser" next)))))))

(ert-deftest agent-workspace-coordinator-dispatch/wakes-on-its-look-or-when-woken ()
  "A napping builder wakes on its look every few minutes, or when another
part wakes it (`agent-workspace-loop-wake'), for an issue that came."
  (agent-workspace-test-dispatch--with-crew "wakes"
    (let* ((agent-workspace-loop-check 0.005)
           (ada (agent-workspace-test-dispatch--create "ada")))
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-dispatch--all-in (list ada) 'nap)
      ;; Its look, every 0.3 s here.
      (let ((one (agent-workspace-test-dispatch--issue project "close: one" "build" 2)))
        (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-test-dispatch--status project one) "closed"))))
        (agent-workspace-test-dispatch--all-in (list ada) 'nap))
      ;; Woken by another part.
      (agent-workspace-loop-set ada nil)
      (should-not (agent-workspace-loop-wake ada))
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-dispatch--all-in (list ada) 'nap)
      (agent-workspace-test-dispatch--quiet ada)
      (let* ((agent-workspace-loop-check nil)
             (two (agent-workspace-test-dispatch--issue project "close: two" "build" 2)))
        (should (agent-workspace-loop-wake ada))
        (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-test-dispatch--status project two) "closed"))))))))

(ert-deftest agent-workspace-coordinator-dispatch/its-looks-not-back-to-back ()
  "bd slower than its looks come (one every 0.3 s here, bd's ready taking
0.6 s more, as a busy machine makes it): a look come while one runs isn't
queued behind it (that one's answer is as new), so the loop is idle
between them; a look asked for meanwhile by something else (.beads
changed) still is (doom-pbk.142: each began as the last answered, never
idle)."
  (agent-workspace-test-dispatch--with-crew "idle"
    (let* ((bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "slow-bd-") t)))
           (bd (executable-find "bd"))
           (exec-path (cons bin exec-path))
           (process-environment (cons (concat "PATH=" bin path-separator (getenv "PATH")) process-environment))
           (agent-workspace-loop-check 0.005))
      (with-temp-file (expand-file-name "bd" bin)
        (insert "#!/bin/sh\n[ \"$1\" = ready ] && sleep 0.6\nexec " (shell-quote-argument bd) " \"$@\"\n"))
      (set-file-modes (expand-file-name "bd" bin) #o755)
      (let ((ada (agent-workspace-test-dispatch--create "ada")))
        (agent-workspace-loop-set ada t)
        (agent-workspace-test-dispatch--all-in (list ada) 'nap 60)
        ;; Idle between its looks.
        (agent-workspace-test-dispatch--quiet ada)
        ;; Its look every few minutes while one runs: nothing more.
        (agent-workspace--dispatch-look project)
        (should (agent-workspace--dispatch-look-get project :work))
        (agent-workspace--dispatch-look-all project 'poll)
        (should-not (agent-workspace--dispatch-look-get project :again))
        ;; .beads changed meanwhile: it looks again.
        (agent-workspace--dispatch-look-all project)
        (should (agent-workspace--dispatch-look-get project :again))
        (agent-workspace-test-dispatch--quiet ada)))))

(ert-deftest agent-workspace-coordinator-dispatch/a-slow-bd-still-gets-somewhere ()
  "bd slower than its looks come (one every 0.3 s here, bd's list taking
0.6 s more): each look's answer is used, then the next look, not thrown
away for it: it naps, then takes an issue that came (doom-pbk.23)."
  (agent-workspace-test-dispatch--with-crew "slow" :real-bd
    (let* ((bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "slow-bd-") t)))
           (real (executable-find "bd"))
           (exec-path (cons bin exec-path))
           (process-environment (cons (concat "PATH=" bin path-separator (getenv "PATH")) process-environment))
           (agent-workspace-loop-check 0.005))
      (with-temp-file (expand-file-name "bd" bin)
        (insert "#!/bin/sh\n[ \"$1\" = list ] && sleep 0.6\nexec " (shell-quote-argument real) " \"$@\"\n"))
      (set-file-modes (expand-file-name "bd" bin) #o755)
      (let ((ada (agent-workspace-test-dispatch--create "ada")))
        (agent-workspace-loop-set ada t)
        (agent-workspace-test-dispatch--all-in (list ada) 'nap 60)
        (let ((one (agent-workspace-test-dispatch--issue project "close: one" "build" 2)))
          (should (equal (agent-workspace-test-dispatch--closed project one) "closed")))))))

;; ====== THE COORDINATOR'S LOOKS ======

(defmacro agent-workspace-test-dispatch--asking (bindings &rest body)
  "BODY with the coordinator's bd commands passing through a function of yours.
BINDINGS: ((ARGS ANSWER) FORM...): FORM... run for each command, ARGS its
arguments, before it runs; ANSWER, a function, to have bd run it now and what
asked for it called.  FORM... not calling ANSWER, it never answers."
  (declare (indent 1))
  (pcase-let ((`((,args ,answer) . ,forms) bindings))
    `(let ((ask (symbol-function 'agent-workspace--bd-ask)))
       (cl-letf (((symbol-function 'agent-workspace--bd-ask)
                  (lambda (project actor ,args callback)
                    (cl-flet ((,answer (&optional before)
                                (funcall ask project actor ,args
                                         (lambda (result)
                                           (when before (funcall before))
                                           (funcall callback result)))))
                      ,@forms))))
         ,@body))))

(ert-deftest agent-workspace-coordinator-dispatch/one-look-for-every-free-agent ()
  "Three builders napping, two issues ready: one look, bd asked for the ready
ones once, gives the more urgent to the one free longest, the other to the
next; the third naps on.  Never two looks at once, though several are asked
for."
  (agent-workspace-test-dispatch--with-crew "one-look"
    (let* ((ada (agent-workspace-test-dispatch--create "ada"))
           (ken (agent-workspace-test-dispatch--create "ken"))
           (liz (agent-workspace-test-dispatch--create "liz"))
           (crew (list ada ken liz))
           (asked 0) (claims nil) (running 0) (most 0))
      (dolist (agent crew) (agent-workspace-loop-set agent t))
      (agent-workspace-test-dispatch--all-in crew 'nap)
      (agent-workspace-test-dispatch--quiet ada)
      (cl-loop for agent in (list ken liz ada) for ago in '(300 200 100)
               do (puthash agent (- (float-time) ago) agent-workspace--queue-rested))
      (let ((later (agent-workspace-test-dispatch--issue project "hold: later" "build" 2))
            (urgent (agent-workspace-test-dispatch--issue project "hold: urgent" "build" 0)))
        (agent-workspace-test-dispatch--asking
            ((args answer)
             (if (not (equal (car args) "ready"))
                 (progn (when (member "--claim" args) (push asked claims))
                        (answer))
               (cl-incf asked)
               (setq most (max most (cl-incf running)))
               (answer (lambda () (cl-decf running)))))
          ;; Asked for by each, as by several changes at once: one look.
          (dolist (_agent crew) (agent-workspace--dispatch-soon project))
          (should (agent-workspace-test-dispatch--wait
                   (lambda () (and (agent-workspace-agent-issue ken) (agent-workspace-agent-issue liz))) 20))
          ;; Both claimed by the first look.
          (should (equal claims '(1 1)))
          ;; Both at work: a fresh session at its desk brings a look too.
          (should (agent-workspace-test-dispatch--wait
                   (lambda () (seq-every-p (lambda (agent) (eq (agent-workspace-agent-state agent) 'working))
                                           (list ken liz)))
                   20))
          (agent-workspace-test-dispatch--quiet ada)
          ;; Two more while one runs: one after it.
          (setq asked 0)
          (dotimes (_ 3) (agent-workspace--dispatch-look project))
          (agent-workspace-test-dispatch--quiet ada)
          (should (= asked 2))
          (should (= most 1)))
        (should (equal (agent-workspace-agent-issue ken) urgent))
        (should (equal (agent-workspace-agent-issue liz) later))
        (should-not (agent-workspace-agent-issue ada))
        (should (eq (agent-workspace-agent-state ada) 'nap))
        (should (= (agent-workspace-test-dispatch--naps project "ada") 1))))))

(ert-deftest agent-workspace-coordinator-dispatch/role-files-checked-once-a-look ()
  "Four workers free: a look checks the role files once, not once for each
role of each worker, and what follows bd's answers doesn't check them
again; one edited since is read by the next look, however soon."
  (agent-workspace-test-dispatch--with-crew "roles-once"
    (let* ((crew (mapcar #'agent-workspace-test-dispatch--create '("ada" "ken" "liz" "max")))
           (ada (car crew))
           (root (agent-workspace--root project))
           (file (expand-file-name ".agent-workspace/roles/painter.md" project))
           (call (symbol-function 'agent-workspace--dispatch-call))
           (answers 0))
      (dolist (agent crew) (agent-workspace-loop-set agent t))
      (agent-workspace-test-dispatch--all-in crew 'nap)
      (agent-workspace-test-dispatch--quiet ada)
      (should (= (agent-workspace-test-dispatch--checks (agent-workspace--dispatch-look root)) 1))
      (agent-workspace-test-dispatch--quiet ada)
      ;; Two issues ready, given out: each answer of bd's or git's.
      (agent-workspace-test-dispatch--issue project "hold: one" "build" 1)
      (agent-workspace-test-dispatch--issue project "hold: two" "build" 1)
      (cl-letf (((symbol-function 'agent-workspace--dispatch-call)
                 (lambda (&rest args)
                   (cl-incf answers)
                   (should (<= (agent-workspace-test-dispatch--checks (apply call args)) 1)))))
        (agent-workspace--dispatch-look root)
        (should (agent-workspace-test-dispatch--wait
                 (lambda () (= (seq-count #'agent-workspace-agent-issue crew) 2)) 20))
        (agent-workspace-test-dispatch--quiet ada))
      (should (> answers 2))
      ;; A role with a label of its own, right after a look.
      (agent-workspace--dispatch-look root)
      (make-directory (file-name-directory file) t)
      (write-region "---\nname: painter\ndescription: paints\nlabels: paint\n---\nPaint.\n" nil file)
      (let* ((free (seq-find (lambda (agent) (not (agent-workspace-agent-issue agent))) crew))
             (labelled (symbol-function 'agent-workspace--dispatch-labels))
             (seen nil))
        (agent-workspace-test-dispatch--quiet ada)
        (cl-letf (((symbol-function 'agent-workspace--dispatch-labels)
                   (lambda (agent) (setq seen (funcall labelled agent)))))
          (agent-workspace--dispatch-look root))
        (should free)
        (should (member "paint" seen))
        (agent-workspace-test-dispatch--quiet ada)))))

(ert-deftest agent-workspace-coordinator-dispatch/role-files-checked-once-as-a-loop-turns-on ()
  "A worker's loop turned on or off, and a new worker's, on from the start:
the role files checked once each."
  (agent-workspace-test-dispatch--with-crew "roles-once-loop"
    (let ((ada (agent-workspace-test-dispatch--create "ada")))
      (should (= (agent-workspace-test-dispatch--checks (agent-workspace-loop-set ada t)) 1))
      (should (= (agent-workspace-test-dispatch--checks (agent-workspace-loop-set ada nil)) 1))
      (let ((agent-workspace-loop t))
        (should (= (agent-workspace-test-dispatch--checks (agent-workspace--dispatch-created-h ada 'created)) 1)))
      (should (agent-workspace-agent-loop ada))
      (agent-workspace-test-dispatch--quiet ada))))

(ert-deftest agent-workspace-coordinator-dispatch/claimed-by-another-first-the-next ()
  "zoe, elsewhere, claims the issue as the coordinator is about to for ada: no
failure, she's free still, and is given the next one."
  (agent-workspace-test-dispatch--with-crew "lost-claim"
    (let* ((first (agent-workspace-test-dispatch--issue project "hold: first" "build" 0))
           (next (agent-workspace-test-dispatch--issue project "hold: next" "build" 2))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (raced nil))
      (agent-workspace-test-dispatch--asking
          ((args answer)
           (when (and (not raced) (equal (seq-take args 3) (list "update" first "--claim")))
             (setq raced t)
             (agent-workspace-test-dispatch--bd "zoe" "update" first "--claim"))
           (answer))
        (agent-workspace-loop-set ada t)
        (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-agent-issue ada) next)) 20)))
      (should raced)
      (should-not (agent-workspace--dispatch-get ada :failures))
      (should (zerop (agent-workspace-test-dispatch--naps project "ada")))
      (should (equal (agent-workspace-test-dispatch--holder project first) '("in_progress" . "zoe"))))))

(ert-deftest agent-workspace-coordinator-dispatch/a-change-during-a-look-one-more ()
  "An issue filed as bd answers a look, too late for it, .beads said changed
meanwhile: it looks once more after, and ada, napping by then, gets it."
  (agent-workspace-test-dispatch--with-crew "once-more"
    (let ((ada (agent-workspace-test-dispatch--create "ada"))
          (id nil))
      (agent-workspace-test-dispatch--asking
          ((args answer)
           (if (or id (not (equal (car args) "ready"))) (answer)
             (setq id t)
             (answer (lambda ()
                       (setq id (agent-workspace-test-dispatch--issue project "hold: late" "build" 1))
                       (agent-workspace--dispatch-look project)))))
        (agent-workspace-loop-set ada t)
        (should (agent-workspace-test-dispatch--wait
                 (lambda () (and (stringp id) (equal (agent-workspace-agent-issue ada) id))) 20)))
      (should (= (agent-workspace-test-dispatch--naps project "ada") 1)))))

(ert-deftest agent-workspace-coordinator-dispatch/moved-as-it-is-claimed-goes-back ()
  "The issue moved to the reviewers between the look and its claim: given back
as it is, no failure, not started on as a builder; then it's given for the
review."
  (agent-workspace-test-dispatch--with-crew "moved"
    (let* ((id (agent-workspace-test-dispatch--issue project "hold: it" "build" 1))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (moved nil))
      (agent-workspace-test-dispatch--asking
          ((args answer)
           (when (and (not moved) (member "--claim" args))
             (setq moved t)
             (agent-workspace-test-dispatch--bd "sam" "update" id "--remove-label" "build" "--add-label" "review"))
           (answer))
        (agent-workspace-loop-set ada t)
        (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-agent-issue ada) id)) 20)))
      (should moved)
      (should (equal (agent-workspace-agent-role ada) "reviewer"))
      (should-not (agent-workspace--dispatch-get ada :failures))
      (should (agent-workspace-test-dispatch--wait (lambda () (agent-workspace-test-dispatch--prompts "ada")) 20))
      (should (= (length (agent-workspace-test-dispatch--prompts "ada")) 1)))))

(defun agent-workspace-test-dispatch--logged (project)
  "What else the coordinator did in PROJECT, by its log, the oldest first.
Its lines of kind coordinator: (ACTION AGENT ISSUE WHY) each."
  (cl-loop for entry in (reverse (agent-workspace-log-entries project))
           when (eq (plist-get entry :kind) 'coordinator)
           collect (mapcar (lambda (key) (plist-get entry key)) '(:action :agent :issue :why))))

(ert-deftest agent-workspace-coordinator-dispatch/what-it-gave-in-the-log ()
  "Each issue it gave, to whom, and why to that one; not one you gave."
  (agent-workspace-test-dispatch--with-crew "gave"
    (let* ((one (agent-workspace-test-dispatch--issue project "hold: one" "test" 0))
           (two (agent-workspace-test-dispatch--issue project "hold: two" "build" 2))
           (yours (agent-workspace-test-dispatch--issue project "hold: yours" "review" 2))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (ken (agent-workspace-test-dispatch--create "ken"))
           (rex (agent-workspace-create :worker t :name "rex")))
      (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state rex) 'desk)) 20))
      (agent-workspace-give rex yours "hold: yours" "task")
      (let ((default-directory project))
        (agent-workspace-test-dispatch--run "bd" "update" two "--assignee" "ken"))
      (agent-workspace-loop-set ken t)
      (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-agent-issue ken) two)) 20))
      (agent-workspace-loop-set ada t)
      (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-agent-issue ada) one)) 20))
      (should (equal (agent-workspace-test-dispatch--logged project)
                     (list (list 'gave "ken" two "it's assigned to it")
                           (list 'gave "ada" one "it's the worker free the longest")))))))

(ert-deftest agent-workspace-coordinator-dispatch/one-you-give-during-a-look ()
  "An issue you give ken, whose loop is off, as bd answers the look that lists
it: his; ada, free, gets the next one."
  (agent-workspace-test-dispatch--with-crew "you-give"
    (let* ((one (agent-workspace-test-dispatch--issue project "hold: one" "build" 0))
           (two (agent-workspace-test-dispatch--issue project "hold: two" "review" 2))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (ken (agent-workspace-test-dispatch--create "ken"))
           (how nil))
      (agent-workspace-test-dispatch--asking
          ((args answer)
           (if (or how (not (equal (car args) "ready"))) (answer)
             (setq how 'asked)
             (answer (lambda ()
                       (agent-workspace-give-issue ken one "hold: one" "task" (lambda (done _why) (setq how done)))))))
        (agent-workspace-loop-set ada t)
        (should (agent-workspace-test-dispatch--wait (lambda () (eq how 'sent)) 20))
        (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-agent-issue ada) two)) 20)))
      (should (equal (agent-workspace-agent-issue ken) one))
      (should-not (agent-workspace-agent-loop ken))
      (should (equal (agent-workspace-test-dispatch--holder project one) '("in_progress" . "ken")))
      (should-not (agent-workspace--dispatch-get ada :failures)))))

(ert-deftest agent-workspace-coordinator-dispatch/an-issue-moved-is-given-at-once ()
  "ken's part done, the issue the reviewers': rex, napping, is given it, no
change of .beads seen and no look every few minutes to wait for."
  (agent-workspace-test-dispatch--with-crew "moves-on"
    (let* ((agent-workspace-agents-talk t)
           (id (agent-workspace-test-dispatch--issue project "hold: it" "build" 1))
           (ken (agent-workspace-test-dispatch--create "ken"))
           (rex (agent-workspace-create :worker t :name "rex")))
      (agent-workspace-test-dispatch--all-in (list rex) 'desk 20)
      (agent-workspace-give-issue ken id "hold: it" "task")
      (agent-workspace-loop-set rex t)
      (agent-workspace-test-dispatch--all-in (list rex) 'nap 20)
      (agent-workspace-test-dispatch--stop-turn ken)
      (agent-workspace-test-dispatch--finish ken "done")
      (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-agent-issue rex) id)) 20)))))

;; ====== FAILURES ======

(ert-deftest agent-workspace-coordinator-dispatch/stops-after-three-failures-in-a-row ()
  "Its turn failing on its issue: tried again, the same issue in its
session; the third failure in a row stops it, stuck, saying why, its issue
still its. Restarted by you: its loop goes on, its issue in progress, so it
waits."
  (agent-workspace-test-dispatch--with-crew "fails"
    (let* ((bad (agent-workspace-test-dispatch--issue project "fail: always" "build" 1))
           (ada (agent-workspace-test-dispatch--create "ada")))
      (agent-workspace-loop-set ada t)
      (should (agent-workspace-test-dispatch--wait (lambda () (agent-workspace--dispatch-get ada :stopped))))
      (should (eq (agent-workspace-agent-state ada) 'stuck))
      (should (string-match-p "\\`stopped looping, 3 failures in a row: .*mock failure"
                              (agent-workspace-agent-error ada)))
      (should (string-match-p "stuck on .*: stopped looping, 3 failures in a row"
                              (substring-no-properties (agent-workspace-state-words ada))))
      (should (equal (agent-workspace-test-dispatch--sessions "ada") (list nil (make-list 3 (format "Work on %s: fail: always" bad)))))
      (let ((room (agent-workspace-test-dispatch--room project "ada")))
        (should (member '("note" . "↻ tries again in 0.2s: 1 of 3 failures in a row") room))
        (should (member '("note" . "↻ tries again in 0.2s: 2 of 3 failures in a row") room))
        (should (seq-find (lambda (entry) (and (equal (car entry) "stuck")
                                               (string-match-p "stopped looping, 3 failures in a row" (cdr entry))))
                          room)))
      ;; Each in the log.
      (should (equal (mapcar #'butlast (agent-workspace-test-dispatch--logged project))
                     (cons (list 'gave "ada" bad) (make-list 3 (list 'failed "ada" bad)))))
      ;; Not tried again.
      (agent-workspace-test-dispatch--sleep 1)
      (should (= (length (agent-workspace-test-dispatch--prompts "ada")) 3))
      (should (equal (agent-workspace-test-dispatch--status project bad) "in_progress"))
      ;; Restarted: its run begins again; its issue still in progress, it waits.
      (agent-workspace-restart ada)
      (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state ada) 'desk))))
      (agent-workspace-test-dispatch--quiet ada)
      (should-not (agent-workspace--dispatch-get ada :stopped))
      (should (eq (agent-workspace-agent-state ada) 'desk))
      (should (= (length (agent-workspace-test-dispatch--prompts "ada")) 3)))))

(defun agent-workspace-test-dispatch--stuck (project)
  "Ada, looping, stopped by failures in a row, holding no issue; one of
PROJECT's ready: (ADA . ID).  bd failed, and answers again."
  (let* ((ada (agent-workspace-test-dispatch--create "ada"))
         (id (agent-workspace-test-dispatch--issue project "close: one" "build" 1)))
    (cl-letf (((symbol-function 'agent-workspace--bd-ask)
               (lambda (_project _actor _args callback) (funcall callback '(error . "bd is broken")))))
      (agent-workspace-loop-set ada t)
      (should (agent-workspace-test-dispatch--wait (lambda () (agent-workspace--dispatch-get ada :stopped)) 20)))
    (should (eq (agent-workspace-agent-state ada) 'stuck))
    (should-not (agent-workspace-agent-issue ada))
    ;; A look's failure is one line, no agent's.
    (should (equal (length (agent-workspace-test-dispatch--logged project)) 3))
    (should-not (seq-some #'cadr (agent-workspace-test-dispatch--logged project)))
    (cons ada id)))

(ert-deftest agent-workspace-coordinator-dispatch/stuck-its-loop-turned-on-takes-the-next ()
  "Stopped by failures, holding no issue: its loop turned off and on, or on
while it's on, and it's no longer stuck, its error gone, and takes the
next ready issue.  Off alone: still stuck."
  (dolist (off '(t nil))
    (agent-workspace-test-dispatch--with-crew (if off "stuck-off-on" "stuck-on")
      (pcase-let ((`(,ada . ,id) (agent-workspace-test-dispatch--stuck project)))
        (when off
          (agent-workspace-loop-set ada nil)
          (agent-workspace-test-dispatch--sleep 0.3)
          (should (eq (agent-workspace-agent-state ada) 'stuck)))
        (should (agent-workspace-loop-set ada t))
        (should-not (eq (agent-workspace-agent-state ada) 'stuck))
        (should-not (agent-workspace-agent-error ada))
        (should (equal (agent-workspace-test-dispatch--closed project id) "closed"))
        (agent-workspace-test-dispatch--all-in (list ada) 'nap 20)
        (should-not (agent-workspace--dispatch-get ada :failures))
        (should (eq (and (member '("note" . "↻ loops again") (agent-workspace-test-dispatch--room project "ada")) t)
                    (not off)))))))

(ert-deftest agent-workspace-coordinator-dispatch/stuck-woken-takes-the-next ()
  "Stopped by failures, holding no issue: woken as it is, or restarted
\(r), or put to sleep and woken (Z twice), it takes the next ready issue."
  (dolist (how '(wake restart sleep))
    (agent-workspace-test-dispatch--with-crew (format "stuck-%s" how)
      (pcase-let ((`(,ada . ,id) (agent-workspace-test-dispatch--stuck project)))
        (pcase how
          ('wake (agent-workspace-wake ada))
          ('restart (agent-workspace-restart ada))
          ('sleep (agent-workspace-sleep ada)
                  (agent-workspace-wake ada)))
        (should-not (agent-workspace-agent-error ada))
        (should (equal (agent-workspace-test-dispatch--closed project id) "closed"))
        (agent-workspace-test-dispatch--all-in (list ada) 'nap 20)
        (should-error (agent-workspace-wake ada) :type 'user-error)))))

(ert-deftest agent-workspace-coordinator-dispatch/stuck-its-loop-turned-on-goes-on-with-its-issue ()
  "Stopped by its issue's failures: its loop turned off and on, or on while
it's on, and it goes on with that issue, in its session; its failures
counted anew.  The issue no longer its meanwhile: the next one."
  (agent-workspace-test-dispatch--with-crew "stuck-holding"
    (let* ((bad (agent-workspace-test-dispatch--issue project "fail: always" "build" 1))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (stopped (lambda (prompts)
                      (should (agent-workspace-test-dispatch--wait (lambda () (agent-workspace--dispatch-get ada :stopped)) 20))
                      (should (equal (agent-workspace-test-dispatch--sessions "ada")
                                     (list nil (make-list prompts (format "Work on %s: fail: always" bad))))))))
      (agent-workspace-loop-set ada t)
      (funcall stopped 3)
      (agent-workspace-loop-set ada nil)
      (agent-workspace-loop-set ada t)
      (should (equal (agent-workspace-agent-issue ada) bad))
      (funcall stopped 6)
      (agent-workspace-loop-set ada t)
      (funcall stopped 9)
      ;; Closed by you while it's stuck.
      (let ((next (agent-workspace-test-dispatch--issue project "close: next" "build" 1)))
        (agent-workspace-test-dispatch--bd "ada" "close" bad)
        (agent-workspace-loop-set ada t)
        (should (equal (agent-workspace-test-dispatch--closed project next) "closed"))
        (should (= (length (agent-workspace-test-dispatch--prompts "ada")) 10))))))

(ert-deftest agent-workspace-coordinator-dispatch/a-turn-that-ends-breaks-the-row ()
  "A failure, then a turn of yours that ends: its failures forgotten, its
try again cancelled."
  (agent-workspace-test-dispatch--with-crew "row"
    (let* ((agent-workspace-loop-retry 30)
           (bad (agent-workspace-test-dispatch--issue project "fail: once" "build" 1))
           (ada (agent-workspace-test-dispatch--create "ada")))
      (agent-workspace-loop-set ada t)
      (should (agent-workspace-test-dispatch--wait (lambda () (eql (agent-workspace--dispatch-get ada :failures) 1))))
      (should (agent-workspace--dispatch-get ada :timer))
      (agent-workspace-send ada "hello" :submit t)
      (should (agent-workspace-test-dispatch--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
      (should-not (agent-workspace--dispatch-get ada :failures))
      (should-not (agent-workspace--dispatch-get ada :timer))
      (agent-workspace-test-dispatch--quiet ada)
      (should (equal (agent-workspace-test-dispatch--prompts "ada") (list (format "Work on %s: fail: once" bad) "hello"))))))

;; ====== WHAT YOU TYPE ======

(ert-deftest agent-workspace-coordinator-dispatch/text-typed-at-its-prompt-waits ()
  "Text typed at a napping agent's prompt, not sent: an issue coming isn't
taken (a fresh session would lose the text), the text still there; the
text gone, it takes it (doom-pbk.63)."
  (agent-workspace-test-dispatch--with-crew "typed"
    (let* ((ada (agent-workspace-test-dispatch--create "ada"))
           (root (agent-workspace-agent-project ada))
           (buffer (agent-workspace-agent-buffer ada)))
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-dispatch--all-in (list ada) 'nap)
      (agent-workspace-test-dispatch--quiet ada)
      (with-current-buffer buffer
        (goto-char (point-max))
        (insert "half a thought"))
      (let ((one (agent-workspace-test-dispatch--issue project "close: one" "build" 2)))
        (agent-workspace-test-dispatch--changed root ada)
        (should (equal (agent-workspace-test-dispatch--status project one) "open"))
        (should (eq (agent-workspace-agent-buffer ada) buffer))
        (should (string-suffix-p "half a thought" (with-current-buffer buffer (buffer-string))))
        ;; Sent, or deleted: it goes on.
        (with-current-buffer buffer
          (delete-region (- (point-max) (length "half a thought")) (point-max)))
        (agent-workspace--dispatch-look-all root)
        (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-test-dispatch--status project one) "closed"))))))))

;; ====== RENAMED ======

(ert-deftest agent-workspace-coordinator-dispatch/renamed-its-issue-follows ()
  "ada, looping, at rest with her issue in progress, renamed ann: the issue
is ann's in bd, and she's given no other meanwhile (doom-pbk.64)."
  (agent-workspace-test-dispatch--with-crew "renamed"
    (let* ((held (agent-workspace-test-dispatch--issue project "hold: the lexer" "build" 1))
           (next (agent-workspace-test-dispatch--issue project "close: the parser" "build" 2))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (root (agent-workspace-agent-project ada))
           (assignee (lambda (id)
                       (let ((default-directory project))
                         (alist-get 'assignee (car (json-parse-string (agent-workspace-test-dispatch--run "bd" "show" id "--json")
                                                                      :object-type 'alist :array-type 'list)))))))
      (agent-workspace-loop-set ada t)
      (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state ada) 'working))))
      (should (equal (funcall assignee held) "ada"))
      (agent-workspace-interrupt ada)
      (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state ada) 'desk))))
      (agent-workspace-test-dispatch--quiet ada)
      (let ((before (float-time)))
        (agent-workspace-rename ada "ann")
        (should (equal (funcall assignee held) "ann"))
        ;; A fetch started before the rename, saying ada's: she keeps it
        ;; (doom-pbk.179).
        (agent-workspace--issues-mine-h root (list :started before
                                                   :issues (list (list :id held :status 'in_progress :assignee "ada")))))
      (should (equal (agent-workspace-agent-issue ada) held))
      (should (agent-workspace-test-dispatch--wait (lambda () (memq (agent-workspace-agent-state ada) '(desk done))) 20))
      (agent-workspace--dispatch-look-all root)
      (agent-workspace-test-dispatch--quiet ada)
      (should (equal (agent-workspace-test-dispatch--status project next) "open"))
      (should (equal (agent-workspace-agent-issue ada) held)))))

(ert-deftest agent-workspace-coordinator-dispatch/renamed-bd-failing ()
  "ada renamed ann, bd failing to change her issue: still ada's, said in the
room as ann's.  Another's since they were listed: nothing said."
  (agent-workspace-test-dispatch--with-crew "renamed-fails"
    (let ((held (agent-workspace-test-dispatch--issue project "the lexer" "build" 1))
          (ada (agent-workspace-test-dispatch--create "ada"))
          (now (symbol-function 'agent-workspace--bd-now))
          (answer nil))
      (should-not (agent-workspace--bd-claim ada held))
      (cl-letf (((symbol-function 'agent-workspace--bd-now)
                 (lambda (project actor args)
                   (if (equal (car args) "update") answer (funcall now project actor args)))))
        (cl-flet ((said (result)
                    (setq answer result)
                    (setf (agent-workspace-agent-name ada) "ann")
                    (agent-workspace--bd-renamed-h ada "ada")
                    ;; A fetch counts again, from now.
                    (should (<= (gethash ada agent-workspace--issue-noted) (float-time)))
                    (seq-filter (lambda (entry) (string-search "couldn't take" (cdr entry)))
                                (agent-workspace-test-dispatch--room project "ann"))))
          (should-not (said '(13 . "Error updating it: assignee mismatch")))
          (should (equal (said (cons 1 (format "Error updating %s: disk I/O error" held)))
                         (list (cons "note" (format "couldn't take %s over, still ada's: disk I/O error" held)))))
          (should (equal (cdr (car (last (said '(timeout . "")))))
                         (format "couldn't take %s over, still ada's: bd didn't answer" held)))))
      (should (equal (agent-workspace-test-dispatch--holder project held) '("in_progress" . "ada"))))))

;; ====== SENT BACK, ASSIGNED ======

(defun agent-workspace-test-dispatch--bd-as (actor project &rest args)
  "Bd run with ARGS in PROJECT as ACTOR."
  (let ((default-directory project)
        (process-environment (cons (concat "BEADS_ACTOR=" actor) process-environment)))
    (apply #'agent-workspace-test-dispatch--run "bd" args)))

(defun agent-workspace-test-dispatch--finish (agent outcome)
  "AGENT's part of its issue ended with OUTCOME: the reply."
  (let ((reply nil))
    (agent-workspace-finish agent outcome (lambda (got) (setq reply got)) :notes "Said.")
    (should (agent-workspace-test-dispatch--wait (lambda () reply) 20))
    (should-not (plist-get reply :error))
    reply))

(ert-deftest agent-workspace-coordinator-dispatch/one-sent-back-for-any-free-agent ()
  "ken builds an issue, rex, who tests it, sends it back while ken works on another: bob,
free, takes it, on its branch, with ken's commits.  One the user assigned to
ken isn't taken by bob, though it's more urgent."
  (agent-workspace-test-dispatch--with-crew "sent-back"
    (let* ((agent-workspace-agents-talk t)
           (issue (agent-workspace-test-dispatch--issue project "hold: the lexer" "build" 2))
           (his (agent-workspace-test-dispatch--issue project "hold: the parser" "build" 0))
           (ken (agent-workspace-test-dispatch--create "ken"))
           (bob (agent-workspace-test-dispatch--create "bob"))
           (rex (agent-workspace-create :worker t :name "rex")))
      (agent-workspace-test-dispatch--all-in (list rex) 'desk)
      (agent-workspace-test-dispatch--bd-as "sam" project "update" his "--assignee" "ken")
      (agent-workspace-test-dispatch--bd-as "ken" project "update" issue "--claim")
      (agent-workspace-give ken issue "hold: the lexer" "task")
      (let ((branch (agent-workspace-agent-branch ken))
            (default-directory (agent-workspace-agent-worktree ken)))
        (write-region "strings\n" nil "lexer")
        (agent-workspace-test-dispatch--run "git" "add" "lexer")
        (agent-workspace-test-dispatch--run "git" "commit" "-q" "-m" "lexer")
        (should (equal (plist-get (agent-workspace-test-dispatch--finish ken "done") :role) "tester"))
        (agent-workspace--note-issue ken nil)
        (agent-workspace-test-dispatch--bd-as "rex" project "update" issue "--claim")
        (agent-workspace-give rex issue "hold: the lexer" "task")
        (should (equal (agent-workspace-agent-branch rex) branch))
        (agent-workspace-send ken "hold, please" :submit t)
        (agent-workspace-test-dispatch--all-in (list ken) 'working)
        (should (equal (plist-get (agent-workspace-test-dispatch--finish rex "changes") :assignee) :null))
        (agent-workspace--note-issue rex nil)
        (agent-workspace-loop-set bob t)
        (should (agent-workspace-test-dispatch--wait
                 (lambda () (seq-some (lambda (prompt) (string-prefix-p (format "Work on %s: " issue) prompt))
                                      (agent-workspace-test-dispatch--prompts "bob")))))
        (should (equal (agent-workspace-agent-issue bob) issue))
        (should (equal (agent-workspace-agent-branch bob) branch))
        (should (file-exists-p (expand-file-name "lexer" (agent-workspace-agent-worktree bob))))
        (should (equal (agent-workspace-agent-branch rex) "agent/rex"))
        (should (equal (agent-workspace-test-dispatch--status project his) "open"))
        (should-not (agent-workspace--dispatch-get bob :failures))))))

(ert-deftest agent-workspace-coordinator-dispatch/one-left-with-changes-not-committed ()
  "ada's issue leaves her, given back or moved while she works, with changes
not committed: said once, the files named, as she rests; it's given to no
other agent, by the coordinator or by you; it's ada's again, before a more urgent
one, her changes there still."
  (dolist (how '(given-back moved))
    (agent-workspace-test-dispatch--with-crew (format "left-%s" how)
      (let* ((issue (agent-workspace-test-dispatch--issue project "hold: the lexer" "build" 2))
             (ada (agent-workspace-test-dispatch--create "ada"))
             (bob (agent-workspace-test-dispatch--create "bob"))
             (said (lambda () (seq-filter (lambda (text) (string-prefix-p (format "left %s " issue) text))
                                          (mapcar #'cdr (agent-workspace-test-dispatch--room project "ada")))))
             (wip nil))
        (agent-workspace-test-dispatch--bd-as "ada" project "update" issue "--claim")
        (agent-workspace-give ada issue "hold: the lexer" "task")
        (setq wip (expand-file-name "wip" (agent-workspace-agent-worktree ada)))
        (write-region "half\n" nil wip)
        (if (eq how 'given-back)
            (agent-workspace--give-back ada)
          (agent-workspace-send ada "hold, please" :submit t)
          (agent-workspace-test-dispatch--all-in (list ada) 'working)
          (agent-workspace-test-dispatch--bd-as "sam" project "update" issue "--status" "open" "--assignee" "")
          (agent-workspace--note-issue ada nil)
          (agent-workspace-test-dispatch--sleep 0.3)
          ;; She may commit them yet.
          (should-not (funcall said))
          (agent-workspace-interrupt ada))
        (should (agent-workspace-test-dispatch--wait said 20))
        (should (string-prefix-p (format "left %s with changes not committed (wip in " issue) (car (funcall said))))
        (should (agent-workspace-test-dispatch--wait
                 (lambda () (equal (agent-workspace-test-dispatch--status project issue) "open")) 20))
        (agent-workspace-loop-set bob t)
        (should (agent-workspace-test-dispatch--wait (lambda () (agent-workspace-test-dispatch--left project "bob" issue)) 20))
        (should (string-search "ada has changes not committed" (car (agent-workspace-test-dispatch--left project "bob" issue))))
        (agent-workspace-test-dispatch--quiet bob)
        (should-not (agent-workspace-test-dispatch--prompts "bob"))
        (agent-workspace-loop-set bob nil)
        (should (string-search "ada has changes not committed"
                               (cadr (should-error (agent-workspace-give-issue bob issue "hold: the lexer" "task")
                                                   :type 'user-error))))
        (should (agent-workspace-test-dispatch--wait
                 (lambda () (equal (agent-workspace-test-dispatch--status project issue) "open")) 20))
        (let ((urgent (agent-workspace-test-dispatch--issue project "hold: urgent" "build" 0)))
          (agent-workspace-loop-set ada t)
          (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-agent-issue ada) issue)) 20))
          (should (file-exists-p wip))
          (should (equal (agent-workspace-test-dispatch--status project urgent) "open"))
          (should (= (length (funcall said)) 1))
          (should-not (agent-workspace--dispatch-get ada :failures)))))))

(ert-deftest agent-workspace-coordinator-dispatch/one-assigned-first ()
  "An issue you assigned to a looping builder (open) is the one he takes,
before a higher priority one nobody has; then that one (doom-pbk.58)."
  (agent-workspace-test-dispatch--with-crew "back"
    (let* ((urgent (agent-workspace-test-dispatch--issue project "close: urgent" "build" 0))
           (back (agent-workspace-test-dispatch--issue project "close: the changes asked" "build" 2))
           (ken (agent-workspace-test-dispatch--create "ken")))
      (let ((default-directory project))
        (agent-workspace-test-dispatch--run "bd" "update" back "--assignee" "ken"))
      (agent-workspace-loop-set ken t)
      (agent-workspace-test-dispatch--all-in (list ken) 'nap 90)
      (should (equal (agent-workspace-test-dispatch--prompts "ken")
                     (list (format "Work on %s: close: the changes asked" back)
                           (format "Work on %s: close: urgent" urgent))))
      (should (equal (agent-workspace-test-dispatch--status project back) "closed"))
      (should (equal (agent-workspace-test-dispatch--status project urgent) "closed")))))

(ert-deftest agent-workspace-coordinator-dispatch/the-branch-held-by-one-at-work ()
  "ada hands her issue on to the reviewers while her turn still runs (on its
branch): rex, looping, isn't given it: its branch hers at work, it's left
for later, said once, no failure counted, not napping;
her turn over, he takes it, on its branch (doom-pbk.59)."
  (agent-workspace-test-dispatch--with-crew "held"
    (let* ((issue (agent-workspace-test-dispatch--issue project "the lexer" "build" 1))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (rex (agent-workspace-create :worker t :name "rex")))
      (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state rex) 'desk)) 20))
      (agent-workspace-give ada issue "the lexer" "task")
      (let ((branch (agent-workspace-agent-branch ada)))
        (agent-workspace-send ada "hold, please" :submit t)
        (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state ada) 'working))))
        ;; Handed on, as she's told, her turn still running.
        (let ((default-directory project)
              (process-environment (cons "BEADS_ACTOR=ada" process-environment)))
          (agent-workspace-test-dispatch--run "bd" "update" issue "--remove-label" "build" "--add-label" "review"
                          "--status" "open" "--assignee" ""))
        (agent-workspace-loop-set rex t)
        (should (agent-workspace-test-dispatch--wait (lambda () (member (cons "note" (format-message "leaves %s for later: %s is ada's: it's working on it"
                                                                              issue branch))
                                                    (agent-workspace-test-dispatch--room project "rex")))))
        (agent-workspace-test-dispatch--quiet rex)
        (agent-workspace-test-dispatch--changed (agent-workspace-agent-project rex) rex)
        (should-not (agent-workspace--dispatch-get rex :failures))
        (should-not (agent-workspace--dispatch-get rex :stopped))
        (should-not (agent-workspace-test-dispatch--prompts "rex"))
        (should (equal (agent-workspace-test-dispatch--status project issue) "open"))
        (should (eq (agent-workspace-agent-state rex) 'desk))
        (should (= (seq-count (lambda (entry) (string-prefix-p "leaves " (cdr entry)))
                              (agent-workspace-test-dispatch--room project "rex"))
                   1))
        ;; Her turn over: he takes it, on its branch.
        (agent-workspace-interrupt ada)
        (should (agent-workspace-test-dispatch--wait (lambda () (member (format "Work on %s: the lexer" issue) (agent-workspace-test-dispatch--prompts "rex")))))
        (should (equal (agent-workspace-agent-branch rex) branch))
        (should-not (agent-workspace--dispatch-get rex :failures))))))

(ert-deftest agent-workspace-coordinator-dispatch/its-role-broken-for-a-while ()
  "The one role with labels, its file saved mid-edit (its front matter not
closed: no labels): a worker's loop pauses, said once, still on, crew.json
keeping it; the file mended, it goes on and takes the next issue
\(doom-pbk.60)."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-dispatch--with-crew "role-broken"
      (let* ((file (expand-file-name ".agent-workspace/roles/tester.md" project))
             (good "---\nname: tester\ndescription: tests\nlabels: test\n---\nTest what you're given.\n"))
        (make-directory (file-name-directory file) t)
        (write-region good nil file)
        (cl-letf* ((roles (symbol-function 'agent-workspace-roles))
                   ((symbol-function 'agent-workspace-roles)
                    (lambda (&optional project) (list (assoc "tester" (funcall roles project)))))
                   (tia (agent-workspace-create :worker t :name "tia"))
                   (root nil))
          (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state tia) 'desk)) 20))
          (setq root (agent-workspace-agent-project tia))
          (agent-workspace-loop-set tia t)
          (agent-workspace-test-dispatch--all-in (list tia) 'nap)
          ;; Saved mid-edit.
          (write-region "---\nname: tester\nlabels: te" nil file)
          (set-file-times file (time-add nil 2))
          (agent-workspace--dispatch-look-all root)
          (agent-workspace-test-dispatch--quiet tia)
          (agent-workspace--dispatch-look-all root)
          (agent-workspace-test-dispatch--quiet tia)
          (should (agent-workspace-agent-loop tia))
          (should (eq (agent-workspace-agent-state tia) 'nap))
          (should (= (seq-count (lambda (entry) (string-prefix-p "⏸ paused: no role it can take has labels now" (cdr entry)))
                                (agent-workspace-test-dispatch--room project "tia"))
                     1))
          (should-not (seq-some (lambda (entry) (string-prefix-p "stopped looping" (cdr entry)))
                                (agent-workspace-test-dispatch--room project "tia")))
          (agent-workspace-crew-save project)
          (let ((tia (seq-find (lambda (entry) (equal (plist-get entry :name) "tia"))
                               (plist-get (json-parse-string (agent-workspace-crew-text project) :object-type 'plist
                                                             :array-type 'list)
                                          :agents))))
            (should (eq (plist-get tia :worker) t))
            (should (eq (plist-get tia :loop) t)))
          ;; Mended: it goes on.
          (write-region good nil file)
          (set-file-times file (time-add nil 4))
          (let ((one (agent-workspace-test-dispatch--issue project "close: one" "test" 2)))
            (agent-workspace--dispatch-look-all root)
            (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-test-dispatch--status project one) "closed"))))
            (should (member '("note" . "▶ goes on: a role it can take has labels again") (agent-workspace-test-dispatch--room project "tia")))))))))

(ert-deftest agent-workspace-coordinator-dispatch/a-worktree-of-another-repository ()
  "A looping agent whose role lists another repository takes an issue
labelled for it: a worktree of it on the issue's branch, its prompt saying
where; the issue closed with nothing committed there, it's removed, said."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-dispatch--with-crew "other-repository"
      (let ((lib (file-name-as-directory (expand-file-name "awl/other-repository-lib" agent-workspace-test-tmp)))
            (file (expand-file-name ".agent-workspace/roles/tester.md" project)))
        (when (file-exists-p lib) (delete-directory lib t))
        (make-directory lib t)
        (let ((default-directory lib)) (agent-workspace-test-dispatch--repository))
        (setq lib (file-name-as-directory (file-truename lib)))
        (make-directory (file-name-directory file) t)
        (write-region (format "---\nname: tester\ndescription: tests\nlabels: test\nrepositories: lib: %s\n---\nTest.\n" lib)
                      nil file)
        (let* ((one (agent-workspace-test-dispatch--issue project "close: the lexer" "test,lib" 2))
               (dir (expand-file-name ".agent-shell/repositories/tia/other-repository-lib" project))
               (tia (agent-workspace-create :worker t :name "tia")))
          (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state tia) 'desk)) 20))
          (agent-workspace-loop-set tia t)
          (agent-workspace-test-dispatch--all-in (list tia) 'nap)
          (should (equal (agent-workspace-test-dispatch--status project one) "closed"))
          (should (equal (agent-workspace-test-dispatch--prompts "tia")
                         (list (format "Work on %s: close: the lexer\n\nIts changes to other repositories go in your worktrees of them, each on its branch: %s's at %s."
                                       one (abbreviate-file-name (directory-file-name lib)) (abbreviate-file-name dir)))))
          (should-not (file-exists-p dir))
          (should (member (cons "note" (format "removed its worktree of other-repository-lib: %s holds nothing main hasn't"
                                               (agent-workspace-issue-branch one "task" "close: the lexer")))
                          (agent-workspace-test-dispatch--room project "tia"))))))))

(defmacro agent-workspace-test-dispatch--with-library (name &rest body)
  "BODY in a crew's project NAME whose testers have another repository, lib.
Its folder is `lib'.  ken, a tester at work on an issue of his own (`his'),
still has the worktree of lib (`dir') on the branch (`branch') of the
issue he finished (`done'), ready for a tester; tia, a worker, at rest,
not looping yet."
  (declare (indent 1))
  `(agent-workspace-test-with-four-starters
     (agent-workspace-test-dispatch--with-crew ,name
       (let ((lib (file-name-as-directory (expand-file-name (concat "awl/" ,name "-lib") agent-workspace-test-tmp)))
             (file (expand-file-name ".agent-workspace/roles/tester.md" project)))
         (when (file-exists-p lib) (delete-directory lib t))
         (make-directory lib t)
         (let ((default-directory lib)) (agent-workspace-test-dispatch--repository))
         (setq lib (file-name-as-directory (file-truename lib)))
         (make-directory (file-name-directory file) t)
         (write-region (format "---\nname: tester\ndescription: tests\nlabels: test\nrepositories: lib: %s\n---\nTest.\n" lib)
                       nil file)
         (let* ((done (agent-workspace-test-dispatch--issue project "close: the lexer" "test,lib" 1))
                (his (agent-workspace-test-dispatch--issue project "the printer" "words" 1))
                (branch (agent-workspace-issue-branch done "task" "close: the lexer"))
                (ken (agent-workspace-create :role "tester" :name "ken" :kind 'mock))
                (tia (agent-workspace-create :worker t :name "tia"))
                (dir (agent-workspace-repository-worktree ken (file-name-nondirectory (directory-file-name lib)))))
           (agent-workspace-test-dispatch--all-in (list ken tia) 'desk)
           (agent-workspace-give ken done "close: the lexer" "task")
           (let ((default-directory dir))
             (write-region "strings\n" nil "lexer")
             (agent-workspace-test-dispatch--run "git" "add" "lexer")
             (agent-workspace-test-dispatch--run "git" "commit" "-q" "-m" "lexer"))
           (agent-workspace-give ken his "the printer" "task")
           (agent-workspace-send ken "hold, please" :submit t)
           (agent-workspace-test-dispatch--all-in (list ken) 'working)
           (should (equal (agent-workspace--worktree-head dir) branch))
           ,@body)))))

(defun agent-workspace-test-dispatch--left (project name id)
  "What PROJECT's room said as the agent NAME left issue ID for later, each."
  (cl-loop for (_ . text) in (agent-workspace-test-dispatch--room project name)
           when (string-prefix-p (format "leaves %s for later: " id) text) collect text))

(ert-deftest agent-workspace-coordinator-dispatch/a-library-s-branch-its-builder-is-done-with ()
  "The issue's branch in another repository still in the worktree of ken, at
work on another issue, nothing uncommitted there: looping tia takes it,
his worktree of it gone."
  (agent-workspace-test-dispatch--with-library "done-with"
    (agent-workspace-loop-set tia t)
    (should (equal (agent-workspace-test-dispatch--closed project done) "closed"))
    (should (eq (agent-workspace-agent-state ken) 'working))
    (should-not (file-exists-p dir))
    (should-not (agent-workspace-test-dispatch--left project "tia" done))
    (should-not (agent-workspace--dispatch-get tia :failures))))

(ert-deftest agent-workspace-coordinator-dispatch/a-library-s-branch-in-use-left-for-later ()
  "Changes not committed in ken's worktree of the library: tia leaves that
issue for later, said once however often she looks, no failure, and takes
the next ready one; then waits, not napping.  Committed, ken's turn over:
she takes it."
  (agent-workspace-test-dispatch--with-library "in-use"
    (let ((next (agent-workspace-test-dispatch--issue project "close: the parser" "test" 2)))
      (write-region "half\n" nil (expand-file-name "wip" dir))
      (agent-workspace-loop-set tia t)
      (should (equal (agent-workspace-test-dispatch--closed project next) "closed"))
      (agent-workspace-test-dispatch--all-in (list tia) 'done)
      (dotimes (_ (1+ agent-workspace-loop-failures))
        (agent-workspace-test-dispatch--changed (agent-workspace-agent-project tia) tia))
      (should (equal (agent-workspace-test-dispatch--left project "tia" done)
                     (list (format "leaves %s for later: %s of in-use-lib is ken's: its worktree has changes not committed"
                                   done branch))))
      (should (equal (agent-workspace-test-dispatch--status project done) "open"))
      (should-not (agent-workspace--dispatch-get tia :failures))
      (should-not (agent-workspace--dispatch-get tia :stopped))
      (should (zerop (agent-workspace-test-dispatch--naps project "tia")))
      (should (file-exists-p (expand-file-name "wip" dir)))
      (delete-file (expand-file-name "wip" dir))
      (agent-workspace-interrupt ken)
      (should (equal (agent-workspace-test-dispatch--closed project done) "closed"))
      (agent-workspace-test-dispatch--all-in (list tia) 'nap))))

(ert-deftest agent-workspace-coordinator-dispatch/one-left-for-later-claimed-by-another ()
  "With an issue left for later, the next one ready is claimed; another agent
claiming it first is no failure: she's free still."
  (agent-workspace-test-dispatch--with-library "raced"
    (let ((next (agent-workspace-test-dispatch--issue project "close: the parser" "test" 2))
          (bd (symbol-function 'agent-workspace--bd-ask))
          (raced nil))
      (write-region "half\n" nil (expand-file-name "wip" dir))
      (cl-letf (((symbol-function 'agent-workspace--bd-ask)
                 (lambda (project actor args callback)
                   (when (and (not raced) (equal (seq-take args 3) (list "update" next "--claim")))
                     (setq raced t)
                     (let ((default-directory project)
                           (process-environment (cons "BEADS_ACTOR=zoe" process-environment)))
                       (agent-workspace-test-dispatch--run "bd" "update" next "--claim")))
                   (funcall bd project actor args callback))))
        (agent-workspace-loop-set tia t)
        (should (agent-workspace-test-dispatch--wait (lambda () raced)))
        (agent-workspace-test-dispatch--quiet tia)
        (agent-workspace-test-dispatch--changed (agent-workspace-agent-project tia) tia))
      (should-not (agent-workspace--dispatch-get tia :failures))
      (should-not (agent-workspace-test-dispatch--prompts "tia"))
      (should (equal (agent-workspace-test-dispatch--status project next) "in_progress")))))

;; ====== A GIVE-BACK BD FAILS ======

(defmacro agent-workspace-test-dispatch--with-give-backs (&rest body)
  "BODY with a stand-in bd whose give-backs do as (gives-back HOW) says.
`fails', with an error; `hangs', not answering in a claim's time, 1 s;
nil, made, as at first."
  (declare (indent 0))
  `(let* ((bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "failing-bd-") t)))
          (doing (expand-file-name "doing" bin))
          (bd (executable-find "bd"))
          (exec-path (cons bin exec-path))
          (process-environment (cons (concat "PATH=" bin path-separator (getenv "PATH")) process-environment))
          (agent-workspace-claim-timeout 1))
     (cl-flet ((gives-back (now) (write-region (format "%s" (or now "")) nil doing nil 'silent)))
       (gives-back nil)
       (with-temp-file (expand-file-name "bd" bin)
         (insert "#!/bin/sh\ncase \"$(cat " (shell-quote-argument doing) "):$*\" in\n"
                 "  fails:*--if-assignee*) echo \"Error updating $2: disk I/O error\" >&2; exit 1;;\n"
                 "  hangs:*--if-assignee*) exec sleep 5;;\n"
                 "esac\nexec " (shell-quote-argument bd) " \"$@\"\n"))
       (set-file-modes (expand-file-name "bd" bin) #o755)
       ,@body)))

(defun agent-workspace-test-dispatch--said (project name text)
  "How many times PROJECT's room said TEXT of the agent NAME."
  (seq-count (lambda (entry) (equal (cdr entry) text)) (agent-workspace-test-dispatch--room project name)))

(defmacro agent-workspace-test-dispatch--left-give-back (how why)
  "tia leaves an issue for later, its give-back HOW, said as WHY.
Its branch another's since git was asked: found once claimed.  Said
once, no failure of hers; it isn't taken for the one she works on, and she
gets the next.  bd well again: it's open and nobody's, and hers once its
branch is free."
  `(agent-workspace-test-dispatch--with-library ,(format "give-back-%s" how)
     (agent-workspace-test-dispatch--with-give-backs
       (let ((next (agent-workspace-test-dispatch--issue project "close: the parser" "test" 2))
             (asked nil)
             (ask (symbol-function 'agent-workspace--pairs-held-then))
             (failed (format "couldn't give %s back, tries again every 0.2s: %s" done ,why)))
         (write-region "half\n" nil (expand-file-name "wip" dir))
         (gives-back ',how)
         (cl-letf (((symbol-function 'agent-workspace--pairs-held-then)
                    (lambda (project pairs then)
                      (if asked (funcall ask project pairs then)
                        (setq asked t)
                        (funcall then nil)))))
           (agent-workspace-loop-set tia t)
           (should (equal (agent-workspace-test-dispatch--closed project next) "closed")))
         (agent-workspace-test-dispatch--all-in (list tia) 'done)
         (agent-workspace-test-dispatch--changed (agent-workspace-agent-project tia) tia)
         (should (equal (agent-workspace-test-dispatch--holder project done) '("in_progress" . "tia")))
         (should-not (agent-workspace-agent-issue tia))
         (should (= (agent-workspace-test-dispatch--said project "tia" failed) 1))
         (should-not (agent-workspace--dispatch-get tia :failures))
         (gives-back nil)
         (should (agent-workspace-test-dispatch--wait
                  (lambda () (equal (agent-workspace-test-dispatch--holder project done) '("open"))) 20))
         (should (agent-workspace-test-dispatch--wait
                  (lambda () (= (agent-workspace-test-dispatch--said project "tia" (format "gave %s back" done)) 1)) 20))
         (should-not agent-workspace--give-backs)
         (agent-workspace-test-dispatch--changed (agent-workspace-agent-project tia) tia)
         (should (= (length (agent-workspace-test-dispatch--left project "tia" done)) 1))
         (delete-file (expand-file-name "wip" dir))
         (agent-workspace-interrupt ken)
         (should (equal (agent-workspace-test-dispatch--closed project done) "closed"))))))

(ert-deftest agent-workspace-coordinator-dispatch/left-for-later-its-give-back-failing ()
  "An issue left for later whose give-back bd fails: said, tried again."
  (agent-workspace-test-dispatch--left-give-back fails "disk I/O error"))

(ert-deftest agent-workspace-coordinator-dispatch/left-for-later-its-give-back-not-answered ()
  "An issue left for later whose give-back bd doesn't answer: the same."
  (agent-workspace-test-dispatch--left-give-back hangs "bd didn't answer in 1s"))

(ert-deftest agent-workspace-coordinator-dispatch/a-give-back-tried-again-takes-it-from-nobody ()
  "An issue whose give-back bd failed, tried again: another agent's since,
it stays that one's; given to the same agent again, it stays its."
  (agent-workspace-test-dispatch--with-crew "give-back-later"
    (agent-workspace-test-dispatch--with-give-backs
      (let ((one (agent-workspace-test-dispatch--issue project "the lexer" "build" 1))
            (two (agent-workspace-test-dispatch--issue project "the parser" "build" 1))
            (ada (agent-workspace-test-dispatch--create "ada")))
        (dolist (id (list one two))
          (should-not (agent-workspace--bd-claim ada id)))
        (gives-back 'fails)
        ;; Its first try over: what waits for it goes on, the try failed.
        (dolist (id (list one two))
          (let ((tried nil))
            (agent-workspace--bd-give-back ada id (lambda () (setq tried t)))
            (should (agent-workspace-test-dispatch--wait (lambda () tried) 20))
            (should (plist-get (agent-workspace--give-back-of ada id) :said))))
        (agent-workspace-test-dispatch--run "bd" "update" one "--assignee" "zoe")
        (should (eq (agent-workspace-give-issue ada two "the parser" "task") 'sent))
        (should-not (agent-workspace--give-back-of ada two))
        (gives-back nil)
        (should (agent-workspace-test-dispatch--wait (lambda () (not agent-workspace--give-backs)) 20))
        (agent-workspace-test-dispatch--sleep 0.5)
        (should (equal (agent-workspace-test-dispatch--holder project one) '("in_progress" . "zoe")))
        (should (equal (agent-workspace-test-dispatch--holder project two) '("in_progress" . "ada")))
        (should (zerop (agent-workspace-test-dispatch--said project "ada" (format "gave %s back" one))))))))

;; ====== A CLAIM, ITS ISSUE GIVEN BACK ======

;; Its runs counted; how it fails by $MODE.
(defconst agent-workspace-test-dispatch--moody-bd
  "#!/bin/sh
n=$(cat \"$0.count\" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > \"$0.count\"
case \"$MODE:$n\" in
  silent-then-claimed:1) exit 1;;
  silent-then-claimed:*) echo \"Error updating $2: issue already claimed by ken\" >&2; exit 1;;
  locked-twice:1|locked-twice:2) echo \"Error: database is locked\" >&2; exit 1;;
  locked-twice:*) exit 0;;
  silent:*) exit 1;;
  claimed:*) echo \"Error updating $2: issue already claimed by ken\" >&2; exit 1;;
  condition:*) exit 13;;
  warned:*) echo \"warning: before\" >&2; echo '[{\"id\":\"demo-1\"}]'; echo \"warning: after\" >&2; exit 0;;
esac
"
  "A stand-in bd failing as $MODE says, its runs counted in bd.count.")

(ert-deftest agent-workspace-coordinator-dispatch/bd-run-again-when-it-fails-for-a-moment ()
  "A claim bd fails for a moment (its database locked by another bd, or
nothing said, as once on a busy machine: \"bd failed\"): run again, three
times at most; its answer then is the claim's. Exit status 13 (an --if-
condition not met) is an answer: not run again."
  (let* ((project (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "bd-again-") t)))
         (bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "moody-bd-") t)))
         (bd (expand-file-name "bd" bin))
         (exec-path (cons bin exec-path))
         (ada (agent-workspace--make-agent :name "ada" :role "builder" :project project)))
    (make-directory (expand-file-name ".beads" project))
    (with-temp-file bd (insert agent-workspace-test-dispatch--moody-bd))
    (set-file-modes bd #o755)
    (cl-flet ((run (mode thunk)
                (delete-file (concat bd ".count"))
                (let ((process-environment (append (list (concat "MODE=" mode)
                                                         (concat "PATH=" bin path-separator (getenv "PATH")))
                                                   process-environment)))
                  (list (funcall thunk)
                        (string-to-number (with-temp-buffer (insert-file-contents (concat bd ".count"))
                                                            (buffer-string)))))))
      (should (equal (run "silent-then-claimed" (lambda () (agent-workspace--bd-claim ada "demo-1")))
                     '("issue already claimed by ken" 2)))
      (should (equal (run "locked-twice" (lambda () (agent-workspace--bd-claim ada "demo-1")))
                     '(nil 3)))
      (should (equal (run "silent" (lambda () (agent-workspace--bd-claim ada "demo-1")))
                     '("bd failed" 3)))
      (should (equal (run "condition" (lambda () (agent-workspace--bd-now project "ada" '("update" "demo-1" "--if-assignee=ada"))))
                     '((13 . "") 1)))
      ;; Its warnings not in its JSON (doom-pbk.171).
      (should (equal (run "warned" (lambda () (agent-workspace--bd-now project "ada" '("list" "--json"))))
                     '((0 . "[{\"id\":\"demo-1\"}]\n") 1)))
      ;; Emacs busy (reading nothing) as bd answers and exits: its answer
      ;; still read, not taken for nothing said and run again.
      (let ((busy (lambda (make &rest args)
                    (prog1 (apply make args)
                      (let ((end (+ (float-time) 0.5)))
                        (while (< (float-time) end)))))))
        (advice-add 'make-process :around busy)
        (unwind-protect
            ;; Its exit seen at once, not at the deadline: its errors' pipe
            ;; read as it's waited for (doom-pbk.184: 10 s, each claim).
            (let ((start (float-time)))
              (should (equal (run "claimed" (lambda () (agent-workspace--bd-claim ada "demo-1")))
                             '("issue already claimed by ken" 1)))
              (should (< (- (float-time) start) (/ agent-workspace-claim-timeout 2.0))))
          (advice-remove 'make-process busy))))))

(ert-deftest agent-workspace-coordinator-dispatch/a-claim-is-made-without-bd-s-backup ()
  "A claim bd writes, then backs its database up before it exits (bd's
backup after a write, every 15 minutes: 10 s and more for a crew's): made
without it (BD_BACKUP_ENABLED false), claimed at once, not waited for past
its write."
  (agent-workspace-test-dispatch--with-crew "claim-no-backup"
    (let ((one (agent-workspace-test-dispatch--issue project "the lexer" "build" 1))
          (ada (agent-workspace--make-agent :name "ada" :role "builder" :project project)))
      (agent-workspace-test-dispatch--slow "backup"
        (let ((start (float-time)))
          (should-not (agent-workspace--bd-claim ada one))
          (should (< (- (float-time) start) (/ agent-workspace-claim-timeout 2.0)))))
      (should (equal (agent-workspace-test-dispatch--holder project one) '("in_progress" . "ada"))))))

(ert-deftest agent-workspace-coordinator-dispatch/a-claim-bd-is-slow-to-end-gives-on ()
  "An issue you give whose claim bd writes, then doesn't end in
`agent-workspace-claim-timeout' (stopped): bd asked, it's claimed for the
agent: given in full, its branch opened, its prompt sent."
  (agent-workspace-test-dispatch--with-crew "claim-slow-to-end"
    (let ((one (agent-workspace-test-dispatch--issue project "the lexer" "build" 1))
          (ada (agent-workspace-test-dispatch--create "ada")))
      (agent-workspace-test-dispatch--slow "after"
        (should (eq (agent-workspace-give-issue ada one "the lexer" "task") 'sent)))
      (should (equal (agent-workspace-test-dispatch--holder project one) '("in_progress" . "ada")))
      (should (equal (agent-workspace-agent-issue ada) one))
      (should (equal (let ((default-directory (agent-workspace-agent-worktree ada)))
                       (string-trim (agent-workspace-test-dispatch--run "git" "branch" "--show-current")))
                     (agent-workspace-issue-branch one "task" "the lexer")))
      (should (agent-workspace-test-dispatch--wait
               (lambda () (member (format "Work on %s: the lexer" one) (agent-workspace-test-dispatch--prompts "ada"))))))))

(ert-deftest agent-workspace-coordinator-dispatch/a-claim-bd-never-made-gives-nothing ()
  "An issue you give whose claim bd doesn't make in time (stopped before
its write): bd asked, it's not the agent's: refused, saying so, the issue
as it was, open and nobody's; nothing noted, nothing sent."
  (agent-workspace-test-dispatch--with-crew "claim-never-made"
    (let ((one (agent-workspace-test-dispatch--issue project "the lexer" "build" 1))
          (ada (agent-workspace-test-dispatch--create "ada")))
      (agent-workspace-test-dispatch--slow "before"
        (should (equal (cadr (should-error (agent-workspace-give-issue ada one "the lexer" "task") :type 'user-error))
                       (format "%s not given to ada: bd didn't answer in 1s, and hadn't claimed it" one))))
      (should (equal (agent-workspace-test-dispatch--holder project one) '("open")))
      (should-not (agent-workspace-agent-issue ada))
      (should-not (agent-workspace-test-dispatch--prompts "ada")))))

(ert-deftest agent-workspace-coordinator-dispatch/a-claim-bd-never-answers-is-given-back ()
  "An issue you give whose claim bd writes, then answers neither it nor
the look after (both stopped): refused, saying so, its claim given back
as bd answers again, open and nobody's. An issue the agent held already
\(given it before): refused the same, still the agent's."
  (agent-workspace-test-dispatch--with-crew "claim-never-answers"
    (let ((one (agent-workspace-test-dispatch--issue project "the lexer" "build" 1))
          (two (agent-workspace-test-dispatch--issue project "the parser" "build" 1))
          (ada (agent-workspace-create :role "builder" :name "ada" :kind 'mock)))
      (agent-workspace-test-dispatch--all-in (list ada) 'desk 20)
      (agent-workspace-test-dispatch--slow "unknown"
        (should (equal (cadr (should-error (agent-workspace-give-issue ada one "the lexer" "task") :type 'user-error))
                       (format "%s not given to ada: bd didn't answer in 1s, nor to a look after: \
its claim given back, if it made one" one))))
      (should (agent-workspace-test-dispatch--wait
               (lambda () (equal (agent-workspace-test-dispatch--holder project one) '("open"))) 20))
      (should-not (agent-workspace-agent-issue ada))
      (should-not (agent-workspace-test-dispatch--prompts "ada"))
      ;; Held already: still hers.
      (should (eq (agent-workspace-give-issue ada two "the parser" "task") 'sent))
      (agent-workspace-test-dispatch--stop-turn ada)
      (agent-workspace-test-dispatch--slow "unknown"
        (should (equal (cadr (should-error (agent-workspace-give-issue ada two "the parser" "task") :type 'user-error))
                       (format "%s not given to ada: bd didn't answer in 1s, nor to a look after: still ada's" two))))
      (agent-workspace-test-dispatch--sleep 1)
      (should (equal (agent-workspace-test-dispatch--holder project two) '("in_progress" . "ada")))
      (should (equal (agent-workspace-agent-issue ada) two)))))

(ert-deftest agent-workspace-coordinator-dispatch/killed-it-gives-its-issue-back ()
  "K on an agent with the issue you gave it in progress, its: open again,
unassigned, in bd, given back as the agent; bd failing: said in the room,
in bd's words (doom-pbk.36), and given back once it no longer does."
  (agent-workspace-test-dispatch--with-crew "give-back"
    (let* ((one (agent-workspace-test-dispatch--issue project "the lexer" "build" 1))
           (two (agent-workspace-test-dispatch--issue project "the parser" "build" 1))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (ken (agent-workspace-test-dispatch--create "ken"))
           (show (lambda (id)
                   (let ((default-directory project))
                     (car (json-parse-string (agent-workspace-test-dispatch--run "bd" "show" id "--json")
                                             :object-type 'alist :array-type 'list))))))
      (agent-workspace-give-issue ada one "the lexer" "task")
      (should (equal (alist-get 'assignee (funcall show one)) "ada"))
      (agent-workspace-kill ada)
      (should (agent-workspace-test-dispatch--wait (lambda () (equal (alist-get 'status (funcall show one)) "open"))))
      (should-not (alist-get 'assignee (funcall show one)))
      ;; bd refusing: said.
      (agent-workspace-give-issue ken two "the parser" "task")
      (let* ((bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "refusing-bd-") t)))
             (real (executable-find "bd"))
             (exec-path (cons bin exec-path))
             (process-environment (cons (concat "PATH=" bin path-separator (getenv "PATH")) process-environment)))
        (with-temp-file (expand-file-name "bd" bin)
          (insert "#!/bin/sh\ncase \"$*\" in *--if-assignee*) echo \"Error updating $2: the database is locked\" >&2; exit 1;; esac\nexec "
                  (shell-quote-argument real) " \"$@\"\n"))
        (set-file-modes (expand-file-name "bd" bin) #o755)
        (agent-workspace-kill ken)
        (should (agent-workspace-test-dispatch--wait
                 (lambda () (member (cons "note" (format "couldn't give %s back, tries again every 0.2s: the database is locked"
                                                         two))
                                    (agent-workspace-test-dispatch--room project "ken")))
                 20)))
      (should (agent-workspace-test-dispatch--wait (lambda () (equal (alist-get 'status (funcall show two)) "open")) 20))
      (should-not (alist-get 'assignee (funcall show two))))))

(ert-deftest agent-workspace-coordinator-dispatch/forgotten-it-gives-its-issue-back ()
  "X (forgotten) on an agent with the issue you gave it in progress, its:
open again, unassigned, as K does (doom-pbk.111)."
  (agent-workspace-test-dispatch--with-crew "forget-give-back"
    (let* ((one (agent-workspace-test-dispatch--issue project "the lexer" "build" 1))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (show (lambda (id)
                   (let ((default-directory project))
                     (car (json-parse-string (agent-workspace-test-dispatch--run "bd" "show" id "--json")
                                             :object-type 'alist :array-type 'list))))))
      (agent-workspace-give-issue ada one "the lexer" "task")
      (should (equal (alist-get 'assignee (funcall show one)) "ada"))
      (agent-workspace-forget ada 'keep)
      (should-not (agent-workspace-agents project))
      (should (agent-workspace-test-dispatch--wait (lambda () (equal (alist-get 'status (funcall show one)) "open"))))
      (should-not (alist-get 'assignee (funcall show one))))))

;; ====== MERGED, ITS ISSUE CLOSED ======

(defmacro agent-workspace-test-dispatch--git-user (&rest body)
  "BODY, git's commits and merges made as a test user (no ~/.gitconfig)."
  (declare (indent 0))
  `(let ((process-environment (append '("GIT_AUTHOR_NAME=T" "GIT_AUTHOR_EMAIL=t@t"
                                        "GIT_COMMITTER_NAME=T" "GIT_COMMITTER_EMAIL=t@t")
                                      process-environment)))
     ,@body))

(defun agent-workspace-test-dispatch--worked (agent file)
  "AGENT's worktree with FILE committed on its branch: its branch."
  (let ((default-directory (agent-workspace-agent-worktree agent)))
    (write-region "done\n" nil file)
    (agent-workspace-test-dispatch--run "git" "add" file)
    (agent-workspace-test-dispatch--run "git" "commit" "-q" "-m" (concat "ada's " file))
    (string-trim (agent-workspace-test-dispatch--run "git" "branch" "--show-current"))))

(ert-deftest agent-workspace-coordinator-dispatch/merging-closes-the-issue ()
  "M on an issue's branch merges it and closes the issue, its reason naming
the branch, the room saying so; a forgotten agent's kept branch too. Not:
a branch of no issue, an issue closed already, with
`agent-workspace-close-on-merge' nil, a merge stopped on conflicts
\(doom-pbk.116)."
  (agent-workspace-test-dispatch--with-crew "merge-closes"
    (agent-workspace-test-dispatch--git-user
      (let* ((one (agent-workspace-test-dispatch--issue project "the lexer" "build" 1 "bug"))
             (two (agent-workspace-test-dispatch--issue project "the parser" "review" 1))
             (three (agent-workspace-test-dispatch--issue project "the docs" "test" 1))
             (ada (agent-workspace-test-dispatch--create "ada"))
             (reason (lambda (id)
                       (let ((default-directory project))
                         (alist-get 'close_reason (car (json-parse-string (agent-workspace-test-dispatch--run "bd" "show" id "--json")
                                                                          :object-type 'alist :array-type 'list)))))))
        ;; An issue's branch: merged, closed.
        (agent-workspace-give-issue ada one "the lexer" "bug")
        (let ((branch (agent-workspace-test-dispatch--worked ada "lexer")))
          (should (string-prefix-p (concat "fix/" one) branch))
          (should (agent-workspace-merge ada))
          (agent-workspace-test-dispatch--closing project one)
          (should (equal (funcall reason one) (format "Merged %s into main" branch)))
          (should (member (cons "note" (format "merged %s into main: %s closed" branch one))
                          (agent-workspace-test-dispatch--room project "ada"))))
        ;; Off: merged, not closed.
        (let ((ken (agent-workspace-test-dispatch--create "ken")))
          (agent-workspace-give-issue ken two "the parser" "task")
          (agent-workspace-test-dispatch--worked ken "parser")
          (let ((agent-workspace-close-on-merge nil))
            (should (agent-workspace-merge ken))
            (agent-workspace-test-dispatch--bd-over)))
        (should (equal (agent-workspace-test-dispatch--status project two) "in_progress"))
        ;; Closed already: nothing more.
        (let* ((liz (agent-workspace-test-dispatch--create "liz"))
               (branch (progn (agent-workspace-give-issue liz three "the docs" "task")
                              (agent-workspace-test-dispatch--worked liz "docs"))))
          (let ((default-directory project))
            (agent-workspace-test-dispatch--run "bd" "close" three "--force" "--reason" "by hand"))
          (should (agent-workspace-merge liz))
          (agent-workspace-test-dispatch--bd-over)
          (should (equal (funcall reason three) "by hand"))
          (should-not (agent-workspace-test-dispatch--room-said project "liz" "closed"))
          (cl-flet ((issue (branch)
                      (let ((answer nil))
                        (agent-workspace--branch-issue project branch (lambda (&rest said) (setq answer said)))
                        (should (agent-workspace-test-dispatch--wait (lambda () answer)))
                        answer)))
            (dolist (none '("fix-the-parser" "agent/ada" "fix/the-parser" "fix/the-old-parser"))
              (should (equal (issue none) '(nil nil))))
            (should (equal (issue branch) (list (cons three "closed") nil)))))))))

(defun agent-workspace-test-dispatch--room-said (project name text)
  "Non-nil if PROJECT's room said something of the agent NAME with TEXT in it."
  (seq-some (lambda (entry) (string-search text (cdr entry))) (agent-workspace-test-dispatch--room project name)))

(defun agent-workspace-test-dispatch--bd-over ()
  "Wait for the bd commands run in the background to have answered."
  (should (agent-workspace-test-dispatch--wait
           (lambda () (not (seq-some (lambda (process) (string-prefix-p "agent-workspace-bd-ask" (process-name process)))
                                     (process-list)))))))

(defun agent-workspace-test-dispatch--closing (project id)
  "Wait for issue ID of PROJECT, its branch merged, to be closed, and said."
  (agent-workspace-test-dispatch--bd-over)
  (should (equal (agent-workspace-test-dispatch--status project id) "closed")))

(ert-deftest agent-workspace-coordinator-dispatch/merging-waits-for-no-bd ()
  "A merge with a bd that takes a second to answer: none waited for, the
merge said at once, its issue not closed yet; closed then, said in the room
and as a message, the window you're in, its cursor and what you type
there as they are.  A forgotten agent's kept branch the same."
  (agent-workspace-test-dispatch--with-crew "merge-waits-not"
    (agent-workspace-test-dispatch--git-user
      (let* ((one (agent-workspace-test-dispatch--issue project "the lexer" "build" 1 "bug"))
             (two (agent-workspace-test-dispatch--issue project "the parser" "test" 1 "bug"))
             (ada (agent-workspace-test-dispatch--create "ada"))
             (ken (agent-workspace-test-dispatch--create "ken"))
             (said nil))
        (agent-workspace-give-issue ada one "the lexer" "bug")
        (agent-workspace-give-issue ken two "the parser" "bug")
        ;; Its turn over: at rest once merged, its branch deleted.
        (should (agent-workspace-test-dispatch--wait (lambda () (agent-workspace-test-dispatch--prompts "ada")) 20))
        (agent-workspace-interrupt ada)
        (should (agent-workspace-test-dispatch--wait (lambda () (memq (agent-workspace-agent-state ada) '(desk done))) 20))
        (let ((lexer (agent-workspace-test-dispatch--worked ada "lexer"))
              (parser (agent-workspace-test-dispatch--worked ken "parser")))
          (agent-workspace-forget ken 'keep)
          (agent-workspace-open t)
          (with-temp-buffer
            (switch-to-buffer (current-buffer))
            (insert "typed after")
            (goto-char 6)
            (let ((window (selected-window))
                  (buffer (current-buffer)))
              (cl-letf (((symbol-function 'message)
                         (lambda (format &rest args) (when format (push (apply #'format format args) said)))))
                (agent-workspace-test-dispatch--second
                  (pcase-dolist (`(,id ,branch ,merge ,text)
                                 (list (list one lexer (lambda () (agent-workspace-merge ada))
                                             (format "Merged %s into main: %s deleted, ada rests on agent/ada" lexer lexer))
                                       ;; Its worktree, kept, has its branch.
                                       (list two parser (lambda () (agent-workspace-merge-kept project parser))
                                             (format "Merged %s into main" parser))))
                    (setq said nil)
                    (should (funcall merge))
                    (should-not waited)
                    (should (member text said))
                    (should-not (equal (agent-workspace-test-dispatch--status project id) "closed"))
                    (insert "X")
                    (agent-workspace-test-dispatch--closing project id)
                    (should-not waited)
                    (should (member (format "Merged %s into main: %s closed" branch id) said))
                    (should (eq (selected-window) window))
                    (should (eq (window-buffer window) buffer))
                    (should (eq (current-buffer) buffer))
                    (should (= (point) (window-point window))))))
              (should (= (point) 8))
              (should (equal (buffer-string) "typedXX after"))))
          (should (member (cons "note" (format "merged %s into main: %s closed" lexer one))
                          (agent-workspace-test-dispatch--room project "ada"))))))))

(ert-deftest agent-workspace-coordinator-dispatch/merging-says-why-bd-closes-nothing ()
  "A merge whose issue bd doesn't close: it stands, and why is said, as a
message and in the room: bd refusing the close, failing or not answering as
it's asked of the issue.  A close bd made, then didn't end: closed."
  (agent-workspace-test-dispatch--with-crew "merge-bd-fails"
    (let* ((one (agent-workspace-test-dispatch--issue project "the lexer" "build" 1))
           (branch (format "task/%s-lexer" one))
           (ada (agent-workspace--make-agent :name "ada" :role "builder" :project project))
           (ask (symbol-function 'agent-workspace--bd-ask))
           (made nil)
           (said nil))
      (pcase-dolist (`(,command ,result ,text)
                     `(("close" (1 . "Error: disk full\nmore") ,(format "; %s not closed: Error: disk full" one))
                       ("close" (timeout . "") ,(format "; %s not closed: bd didn't answer in 10s" one))
                       ("show" (1 . "Error: no beads database found") "; its issue not closed: Error: no beads database found")
                       ("show" (timeout . "") "; its issue not closed: bd didn't answer in 10s")
                       ("close" made ,(format ": %s closed" one))))
        (setq said nil)
        (cl-letf (((symbol-function 'agent-workspace--bd-ask)
                   (lambda (project actor args callback)
                     (cond ((not (equal (car args) command)) (funcall ask project actor args callback))
                           ((eq result 'made)
                            (setq made t)
                            (funcall ask project actor args (lambda (_) (funcall callback '(timeout . "")))))
                           (t (funcall callback result)))))
                  ((symbol-function 'message)
                   (lambda (format &rest args) (when format (push (apply #'format format args) said)))))
          (agent-workspace--merged-close project branch "main" ada)
          (agent-workspace-test-dispatch--bd-over))
        ;; Not what bd, still running for the test before, says.
        (should (equal (seq-filter (lambda (text) (string-prefix-p "Merged " text)) said)
                       (list (format "Merged %s into main%s" branch text))))
        (should (equal (car (last (agent-workspace-test-dispatch--room project "ada")))
                       (cons "note" (format "merged %s into main%s" branch text))))
        (should (equal (agent-workspace-test-dispatch--status project one) (if made "closed" "open")))))))

(ert-deftest agent-workspace-coordinator-dispatch/merging-closes-without-bd-s-backup ()
  "A merged branch's issue closed, bd backing its database up before it exits
after that write: closed without it, said at once."
  (agent-workspace-test-dispatch--with-crew "merge-no-backup"
    (let ((one (agent-workspace-test-dispatch--issue project "the lexer" "build" 1)))
      (agent-workspace-test-dispatch--slow "backup"
        (let ((start (float-time)))
          (agent-workspace--merged-close project (format "task/%s-lexer" one) "main")
          (agent-workspace-test-dispatch--bd-over)
          (should (< (- (float-time) start) 4))))
      (should (equal (agent-workspace-test-dispatch--status project one) "closed")))))

(ert-deftest agent-workspace-coordinator-dispatch/a-kept-branch-merged-closes-its-issue ()
  "A forgotten agent's branch merged (the branches view's M) closes its issue;
a merge stopped on conflicts closes nothing."
  (agent-workspace-test-dispatch--with-crew "merge-kept"
    (agent-workspace-test-dispatch--git-user
      (let* ((one (agent-workspace-test-dispatch--issue project "the lexer" "build" 1 "bug"))
             (two (agent-workspace-test-dispatch--issue project "the parser" "build" 1 "bug"))
             (ada (agent-workspace-test-dispatch--create "ada"))
             (ken (agent-workspace-test-dispatch--create "ken")))
        (agent-workspace-give-issue ada one "the lexer" "bug")
        (let ((branch (agent-workspace-test-dispatch--worked ada "lexer")))
          (agent-workspace-forget ada 'keep)
          (should (agent-workspace-merge-kept project branch))
          (agent-workspace-test-dispatch--closing project one))
        ;; Conflicts: README changed on both sides.
        (agent-workspace-give-issue ken two "the parser" "bug")
        (let ((default-directory (agent-workspace-agent-worktree ken)))
          (write-region "ken's\n" nil "README")
          (agent-workspace-test-dispatch--run "git" "commit" "-q" "-am" "ken's README"))
        (let ((default-directory project))
          (write-region "yours\n" nil "README")
          (agent-workspace-test-dispatch--run "git" "commit" "-q" "-am" "your README"))
        (should-not (agent-workspace-merge ken))
        (agent-workspace-test-dispatch--bd-over)
        (let ((default-directory project))
          (agent-workspace-test-dispatch--run "git" "merge" "--abort"))
        (should (equal (agent-workspace-test-dispatch--status project two) "in_progress"))))))

;; ====== THE SAVED CREW ======

(ert-deftest agent-workspace-coordinator-dispatch/reopening-never-starts-one ()
  "With `agent-workspace-loop' nil (as before doom-pbk.137): its loop in
crew.json; the crew started again from it brings it back asleep, still
looping, its session not started, no issue taken; woken, it takes one."
  (agent-workspace-test-dispatch--with-crew "reopen"
    (let ((ada (agent-workspace-test-dispatch--create "ada")))
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-dispatch--all-in (list ada) 'nap)
      (agent-workspace-crew-save project)
      (should (equal (car (plist-get (car (agent-workspace-crew-read project)) :agents))
                     '(:name "ada" :worker t :colour "blue" :loop t)))
      (agent-workspace-close project))
    (let ((one (agent-workspace-test-dispatch--issue project "close: one" "build" 2)))
      (should (agent-workspace--crew-start project))
      (let ((ada (agent-workspace-agent "ada" project)))
        (should (eq (agent-workspace-agent-state ada) 'asleep))
        (should (agent-workspace-agent-loop ada))
        (agent-workspace-test-dispatch--changed (agent-workspace-agent-project ada) ada)
        (should-not (agent-workspace-agent-buffer ada))
        (should (eq (agent-workspace-agent-state ada) 'asleep))
        (should (equal (agent-workspace-test-dispatch--status project one) "open"))
        ;; Asleep, looping: both in crew.json.
        (let ((entry (car (plist-get (json-parse-string (agent-workspace-crew-text project) :object-type 'plist
                                                        :array-type 'list)
                                     :agents))))
          (should (eq (plist-get entry :asleep) t))
          (should (eq (plist-get entry :loop) t)))
        ;; Woken: it loops.
        (agent-workspace-wake ada)
        (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-test-dispatch--status project one) "closed"))))))))

(ert-deftest agent-workspace-coordinator-dispatch/reopening-brings-them-back-awake ()
  "By default (`agent-workspace-loop' t): the crew started again from
crew.json brings a looping agent back awake, and it takes the next ready
issue; one you put to sleep stays asleep, still looping (doom-pbk.137)."
  (agent-workspace-test-dispatch--with-crew "reopen-awake"
    (let ((ada (agent-workspace-test-dispatch--create "ada"))
          (ken (agent-workspace-test-dispatch--create "ken")))
      (agent-workspace-loop-set ada t)
      (agent-workspace-loop-set ken t)
      (agent-workspace-test-dispatch--all-in (list ada ken) 'nap)
      (agent-workspace-sleep ken)
      (agent-workspace-crew-save project)
      (should (equal (mapcar (lambda (entry) (list (plist-get entry :name) (plist-get entry :loop)
                                                   (plist-get entry :asleep)))
                             (plist-get (car (agent-workspace-crew-read project)) :agents))
                     '(("ada" t nil) ("ken" t t))))
      (agent-workspace-close project))
    (let ((agent-workspace-loop t)
          (one (agent-workspace-test-dispatch--issue project "close: one" "build" 2)))
      (should (agent-workspace--crew-start project))
      (let ((ada (agent-workspace-agent "ada" project))
            (ken (agent-workspace-agent "ken" project)))
        (should (agent-workspace-agent-loop ada))
        (should-not (eq (agent-workspace-agent-state ada) 'asleep))
        ;; Awake, it takes the ready issue by itself.
        (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-test-dispatch--status project one) "closed"))))
        (should (member (cons "issue" (format "took %s: close: one" one)) (agent-workspace-test-dispatch--room project "ada")))
        (agent-workspace-test-dispatch--all-in (list ada) 'nap)
        ;; Put to sleep by you: asleep, still looping, nothing taken.
        (should (eq (agent-workspace-agent-state ken) 'asleep))
        (should (agent-workspace-agent-loop ken))
        (should-not (agent-workspace-agent-buffer ken))
        (should-not (member (format "Work on %s: close: one" one) (agent-workspace-test-dispatch--prompts "ken")))))))

(ert-deftest agent-workspace-coordinator-dispatch/a-new-worker-loops-from-the-start ()
  "By default (`agent-workspace-loop' t): a new worker loops from the start
\(said in the room after it joined; crew.json keeps it) and takes a ready
issue by itself; an agent with a role doesn't, a builder either, nor a worker
of a project without Beads; nil, none does (doom-pbk.137)."
  (agent-workspace-test-dispatch--with-crew "from-the-start"
    (let* ((agent-workspace-loop t)
           (one (agent-workspace-test-dispatch--issue project "close: one" "build" 2))
           (rex (agent-workspace-create :role "builder" :name "rex" :kind 'mock))
           (sam (agent-workspace-create :role "scribe" :name "sam" :kind 'mock))
           (ada (agent-workspace-create :worker t :name "ada")))
      (should (equal (mapcar #'agent-workspace-agent-loop (list ada rex sam)) '(t nil nil)))
      (should (agent-workspace-test-dispatch--wait (lambda () (equal (agent-workspace-test-dispatch--status project one) "closed"))))
      (agent-workspace-test-dispatch--all-in (list ada) 'nap)
      (dolist (agent (list rex sam))
        (should (eq (agent-workspace-agent-state agent) 'desk))
        (should-not (agent-workspace-test-dispatch--prompts (agent-workspace-agent-name agent))))
      ;; Said after it joined.
      (let ((room (agent-workspace-test-dispatch--room project "ada")))
        (should (equal (car (car room)) "joined"))
        (should (equal (cadr room) '("note" . "↻ loops: once free, it's given the next ready issue, of any role"))))
      (dolist (name '("rex" "sam"))
        (should-not (seq-find (lambda (entry) (string-search "loops" (cdr entry)))
                              (agent-workspace-test-dispatch--room project name))))
      (agent-workspace-crew-save project)
      (should (equal (sort (mapcar (lambda (entry) (list (plist-get entry :name) (plist-get entry :loop)))
                                   (plist-get (car (agent-workspace-crew-read project)) :agents))
                           (lambda (a b) (string< (car a) (car b))))
                     '(("ada" t) ("rex" nil) ("sam" nil)))))
    ;; With it nil: a new worker doesn't loop.
    (let* ((agent-workspace-loop nil)
           (ken (agent-workspace-create :worker t :name "ken")))
      (should-not (agent-workspace-agent-loop ken))))
  ;; A project without Beads: none loops, nothing said.
  (agent-workspace-test-with-reset
    (let* ((agent-workspace-loop t)
           (agent-workspace--crews (make-hash-table :test #'equal))
           (project (agent-workspace-test-dispatch--project "from-the-start-no-beads" 'none))
           (ada (agent-workspace--make-agent :name "ada" :state 'waking :project project)))
      (agent-workspace--worker-set ada t)
      (puthash project (list ada) agent-workspace--crews)
      (agent-workspace--dispatch-created-h ada 'created)
      (should-not (agent-workspace-agent-loop ada)))))

;; ====== ITS ISSUE'S FLOW, AS ITS SESSION STARTS ======

(defun agent-workspace-test-dispatch--told (agent)
  "What AGENT's session was told as it started."
  (with-current-buffer (agent-workspace-agent-buffer agent)
    (map-nested-elt agent-shell--state '(:agent-config :agent-workspace-context))))

(defun agent-workspace-test-dispatch--bd (actor &rest args)
  "Bd run with ARGS as ACTOR, in `default-directory'."
  (let ((process-environment (cons (concat "BEADS_ACTOR=" actor) process-environment)))
    (apply #'agent-workspace-test-dispatch--run "bd" args)))

(defun agent-workspace-test-dispatch--reviewer ()
  "Ada, a reviewer (the stand-in), at the desk."
  (let ((ada (agent-workspace-create :role "reviewer" :name "ada" :kind 'mock)))
    (agent-workspace-test-dispatch--all-in (list ada) 'desk 20)
    ada))

(defun agent-workspace-test-dispatch--again (agent how)
  "AGENT's session started again, HOW: `restart', or `sleep' and woken.
What it's told; no turn started by it."
  (let ((prompts (length (agent-workspace-test-dispatch--prompts (agent-workspace-agent-name agent)))))
    (if (eq how 'restart)
        (agent-workspace-restart agent)
      (agent-workspace-sleep agent)
      (agent-workspace-wake agent))
    (agent-workspace-test-dispatch--all-in (list agent) 'desk 20)
    (agent-workspace-test-dispatch--sleep 0.3)
    (should (eq (agent-workspace-agent-state agent) 'desk))
    (should (= (length (agent-workspace-test-dispatch--prompts (agent-workspace-agent-name agent))) prompts))
    (agent-workspace-test-dispatch--told agent)))

(ert-deftest agent-workspace-coordinator-dispatch/started-again-told-its-issue-s-step ()
  "Started again (r), or put to sleep and woken, holding an issue at the
user's approval: told that step and where each outcome leads, by its labels
now, no turn started. Its flow not to be followed: told to ask the user."
  (agent-workspace-test-dispatch--with-crew "flow-again"
    (agent-workspace-test-flows agent-workspace-test-flows--data
      (let ((id (agent-workspace-test-dispatch--issue project "Lexer" "flow:ticket,review,step:review" 2))
            (ada (agent-workspace-test-dispatch--reviewer)))
        (should-not (string-search "You hold the issue" (agent-workspace-test-dispatch--told ada)))
        (agent-workspace-give-issue ada id "Lexer" "task")
        ;; The stand-in works on it until it's stopped.
        (should (agent-workspace-test-dispatch--wait (lambda () (agent-workspace-test-dispatch--prompts "ada")) 20))
        (agent-workspace-test-dispatch--bd "ada" "update" id "--remove-label" "step:review" "--add-label" "step:approve")
        (dolist (how '(restart sleep))
          (let ((told (agent-workspace-test-dispatch--again ada how)))
            (should (string-search (format "You hold the issue %s (Lexer) already" id) told))
            (should (string-search "It's in the flow ticket, at its step approve" told))
            (should (string-search "\n\napprove, the user's step: ask them which outcome it is" told))
            (should (string-search "- approved: on to publish, yours too, you keep the issue, when" told))
            (should (string-search (format " finish %s --outcome approved --notes" id) told))
            (should (string-search "- changes: back to build, " told))))
        (agent-workspace-test-dispatch--bd "ada" "update" id "--remove-label" "step:approve" "--add-label" "step:aprove")
        (dolist (how '(restart sleep))
          (let ((told (agent-workspace-test-dispatch--again ada how)))
            (should (string-search "Its flow can't be followed: step:aprove: no such step in ticket" told))
            (should (string-search "Until they answer, merge nothing" told))))))))

(ert-deftest agent-workspace-coordinator-dispatch/started-again-with-no-flow-s-issue ()
  "Started again with no issue, one in no flow, or one no longer its:
told what an agent with none is."
  (agent-workspace-test-dispatch--with-crew "flow-none"
    (agent-workspace-test-flows agent-workspace-test-flows--data
      (let* ((plain (agent-workspace-test-dispatch--issue project "Plain" "review" 2))
             (flow (agent-workspace-test-dispatch--issue project "Lexer" "flow:ticket,review,step:review" 2))
             (ada (agent-workspace-test-dispatch--reviewer))
             (none (agent-workspace-test-dispatch--told ada)))
        (should (equal (agent-workspace-test-dispatch--again ada 'restart) none))
        (agent-workspace-test-dispatch--bd "ada" "update" plain "--claim")
        (agent-workspace--note-issue ada plain "Plain")
        (should (equal (agent-workspace-test-dispatch--again ada 'restart) none))
        ;; Handed on, the crew's list not fetched since.
        (agent-workspace-test-dispatch--bd "ken" "update" flow "--claim")
        (agent-workspace--note-issue ada flow "Lexer")
        (should (equal (agent-workspace-test-dispatch--again ada 'restart) none))))))

(ert-deftest agent-workspace-coordinator-dispatch/its-step-told-once ()
  "An issue given to a session started fresh for it, by the coordinator, or the
one an agent's made for: its step in the message that gives it, not as the
session starts too. Made for one with a prompt of its own: as it starts."
  (agent-workspace-test-dispatch--with-crew "flow-once"
    (agent-workspace-test-flows agent-workspace-test-flows--data
      (let* ((ids (mapcar (lambda (title) (agent-workspace-test-dispatch--issue project title "flow:ticket,build" 2))
                          '("close: one" "close: two" "close: three" "close: four")))
             (once (lambda (agent id)
                     (should (equal (agent-workspace-test-dispatch--closed project id) "closed"))
                     (should (agent-workspace-test-dispatch--wait
                              (lambda () (memq (agent-workspace-agent-state agent) '(done desk nap))) 20))
                     (should-not (string-search "You hold the issue" (agent-workspace-test-dispatch--told agent)))
                     (should (seq-find (lambda (prompt) (and (string-prefix-p (format "Work on %s: " id) prompt)
                                                             (string-search "\n\nbuild, your step now:" prompt)))
                                       (agent-workspace-test-dispatch--prompts (agent-workspace-agent-name agent))))))
             (ken (agent-workspace-create :role "builder" :name "ken" :kind 'mock
                                          :issue (car ids) :issue-title "close: one")))
        (funcall once ken (car ids))
        ;; Its session had a turn: fresh for the next.
        (agent-workspace-give-issue ken (cadr ids) "close: two" "task")
        (funcall once ken (cadr ids))
        (should (= (length (agent-workspace-test-dispatch--sessions "ken")) 2))
        (let ((max (agent-workspace-create :role "builder" :name "max" :kind 'mock :prompt "Look at it"
                                           :issue (nth 3 ids) :issue-title "close: four")))
          (should (string-search (format "You hold the issue %s (close: four) already" (nth 3 ids))
                                 (agent-workspace-test-dispatch--told max))))
        ;; By the coordinator.
        (let ((kim (agent-workspace-test-dispatch--create "kim")))
          (agent-workspace-loop-set kim t)
          (funcall once kim (nth 2 ids)))))))

;; ====== NOTHING YOU DO WAITS ======
;; Each action that needs bd or a worktree, with a bd and a `git worktree
;; add' that take a second: Emacs waits for neither.

(defun agent-workspace-test-dispatch--waiting (function)
  "FUNCTION's value, and the seconds Emacs waited in it: (VALUE . SECONDS).
Waited: slept, for a process's output too, or for a bd or a git worktree run
in the foreground.  Not how long it took: on a busy machine that's over a
second with nothing waited for."
  (let* ((seconds 0)
         (inside nil)
         (timed (lambda (wait &rest args)
                  (if inside (apply wait args)
                    (let ((start (float-time)))
                      (setq inside t)
                      (unwind-protect (apply wait args)
                        (setq inside nil
                              seconds (+ seconds (- (float-time) start))))))))
         (ran (lambda (run program &rest args)
                (apply (if (or (equal (file-name-nondirectory program) "bd") (member "worktree" args))
                           (apply-partially timed run)
                         run)
                       program args)))
         (waits '(accept-process-output sleep-for sit-for)))
    (unwind-protect
        (progn
          (dolist (wait waits) (advice-add wait :around timed))
          (advice-add 'call-process :around ran)
          (let ((value (funcall function)))
            (cons value seconds)))
      (dolist (wait waits) (advice-remove wait timed))
      (advice-remove 'call-process ran))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-told-from-a-busy-machine ()
  "What the tests below measure: a wait for a slow process, in the background
or the foreground, counted whole; a second of work with no wait, not at all."
  (cl-flet ((seconds (function) (cdr (agent-workspace-test-dispatch--waiting function))))
    (should (< (seconds (lambda () (let ((end (+ (float-time) 1.1))) (while (< (float-time) end))))) 0.1))
    (should (>= (seconds (lambda ()
                           (let ((process (make-process :name "slow" :command '("sleep" "1") :connection-type 'pipe
                                                        :noquery t)))
                             (while (process-live-p process) (accept-process-output process 0.05)))))
                0.9))
    (should (>= (seconds (lambda () (sit-for 1))) 0.9))
    (let* ((bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "waiting-") t)))
           (exec-path (cons bin exec-path)))
      (dolist (program '("bd" "git"))
        (write-region "#!/bin/sh\nsleep 1\n" nil (expand-file-name program bin) nil 'silent)
        (set-file-modes (expand-file-name program bin) #o755))
      (should (>= (seconds (lambda () (process-file "bd" nil nil nil "show"))) 0.9))
      (should (>= (seconds (lambda () (process-lines "git" "worktree" "add"))) 0.9)))
    (should (equal (car (agent-workspace-test-dispatch--waiting (lambda () 'its-value))) 'its-value))))

(defmacro agent-workspace-test-dispatch--unblocked (name &rest body)
  "BODY in a new project NAME with a flow (check) and a crew file (trio).
Its builders have another repository (label lib); starters as they come.
\(slow BODY...): bd and git slow.  (quick FUNCTION): FUNCTION called, which
doesn't wait for a bd or a git that takes a second."
  (declare (indent 1))
  `(agent-workspace-test-with-four-starters
     (agent-workspace-test-dispatch--with-crew ,name
       (let ((lib (file-name-as-directory (expand-file-name ,(concat "awl/" name "-lib") agent-workspace-test-tmp)))
             (file (expand-file-name ".agent-workspace/roles/builder.md" project))
             (agent-workspace-kind 'mock)
             (flows '(("check" :name "check"
                       :jobs (("work" :name "work" :role "builder" :outcomes (("ok" . end))))))))
         (when (file-exists-p lib) (delete-directory lib t))
         (make-directory lib t)
         (let ((default-directory lib)) (agent-workspace-test-dispatch--repository))
         (make-directory (file-name-directory file) t)
         (write-region (format "---\nname: builder\ndescription: builds\nlabels: build\nrepositories: lib: %s\n---\nBuild.\n"
                               lib)
                       nil file nil 'silent)
         (make-directory (expand-file-name ".agent-workspace/crews" project) t)
         (write-region "---\nname: trio\ndescription: three\nagents: builder 2, reviewer\n---\n" nil
                       (expand-file-name ".agent-workspace/crews/trio.md" project) nil 'silent)
         (cl-letf (((symbol-function 'agent-workspace-flows) (lambda (&optional _project) flows)))
           (cl-flet ((quick (function)
                       (pcase-let ((`(,value . ,seconds) (agent-workspace-test-dispatch--waiting function)))
                         (should (< seconds 0.9))
                         value)))
             (ignore #'quick)
             ,@body))))))

(defmacro agent-workspace-test-dispatch--both-slow (&rest body)
  "BODY with a bd and a git that take a second: neither waited for in it."
  (declare (indent 0))
  `(agent-workspace-test-dispatch--second
     (agent-workspace-test-with-slow-git 1
       (prog1 (progn ,@body)
         (should-not waited)
         (should (= (waited "worktree add") 0))))))

(defun agent-workspace-test-dispatch--lib-issue (project title)
  "A ready issue of PROJECT titled TITLE, in the flow, naming the library."
  (agent-workspace-test-dispatch--issue project title "build,lib,flow:check" 1))

(defun agent-workspace-test-dispatch--held (project name title)
  "A builder NAME of PROJECT at rest, holding an issue titled TITLE.  (AGENT . ID)."
  (let ((id (agent-workspace-test-dispatch--lib-issue project title))
        (agent (agent-workspace-test-dispatch--create name)))
    (agent-workspace-give-issue agent id title "task")
    (agent-workspace-test-dispatch--stop-turn agent)
    (cons agent id)))

(defun agent-workspace-test-dispatch--worktrees (project)
  "The names of the folders of PROJECT's agents' worktrees, sorted."
  (sort (mapcar (lambda (worktree) (file-name-nondirectory (directory-file-name (plist-get worktree :dir))))
                (cdr (agent-workspace--worktrees project)))
        #'string<))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-made-for-an-issue ()
  "c on an issue: the agent in the crew at once, its line saying what it
waits for; then its issue claimed, its worktree and the library's on the
issue's branch, its first message sent.  The issue refused to another
meanwhile.  What you type elsewhere, your cursor and your window: as they are."
  (agent-workspace-test-dispatch--unblocked "unblocked-c"
    (let ((one (agent-workspace-test-dispatch--lib-issue project "the lexer"))
          (agent-workspace--giving-slow 0.3)
          (said nil))
      (with-temp-buffer
        (switch-to-buffer (current-buffer))
        (insert "half a sentence")
        (goto-char 5)
        (let ((window (selected-window)) (buffer (current-buffer)))
          (agent-workspace-test-dispatch--both-slow
            (cl-flet ((make (name)
                        (agent-workspace-create :role "builder" :name name :issue one :issue-title "the lexer"
                                                :issue-type "task" :then (lambda (_agent why) (push why said)))))
              (let ((ada (quick (lambda () (make "ada")))))
                (should (equal (agent-workspace-agents project) (list ada)))
                (should (equal (agent-workspace-state-text ada) (format "waking up, being given %s" one)))
                (should (equal (cadr (should-error (make "ken") :type 'user-error))
                               (format-message "%s not given to ken: it's being given to ada already" one)))
                (should (agent-workspace-test-dispatch--wait
                         (lambda () (equal (agent-workspace-state-text ada)
                                           (format "waking up, being given %s: waiting for bd" one)))
                         10))
                (should (agent-workspace-test-dispatch--wait
                         (lambda () (equal (agent-workspace-state-text ada) "waking up: making its worktree")) 10))
                (should (agent-workspace-test-dispatch--wait
                         (lambda () (agent-workspace-test-dispatch--prompts "ada")) 20))
                (should (equal said '(nil)))
                (should (equal (agent-workspace-agent-issue ada) one))
                (should (string-prefix-p (format "task/%s" one) (agent-workspace-agent-branch ada)))
                (should (equal (mapcar (lambda (worktree) (plist-get worktree :branch))
                                       (agent-workspace-agent-repositories ada))
                               (list (agent-workspace-agent-branch ada))))
                (should (string-search "It's in the flow check, at its step work"
                                       (car (agent-workspace-test-dispatch--prompts "ada")))))))
          (should (eq (selected-window) window))
          (should (eq (window-buffer window) buffer))
          (should (equal (list (point) (buffer-string)) '(5 "half a sentence")))))
      (should (equal (agent-workspace-test-dispatch--holder project one) '("in_progress" . "ada"))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-made-for-one-taken ()
  "c on an issue another agent has by then: why, and nothing of it left:
no agent, worktree nor branch, the issue the other's still."
  (agent-workspace-test-dispatch--unblocked "unblocked-taken"
    (let ((one (agent-workspace-test-dispatch--lib-issue project "the lexer")) (said nil))
      (agent-workspace-test-dispatch--bd "zed" "update" one "--claim")
      (agent-workspace-create :role "builder" :name "ada" :issue one :issue-title "the lexer"
                              :then (lambda (_agent why) (push why said)))
      (should (agent-workspace-test-dispatch--wait (lambda () said) 20))
      (should (= (length said) 1))
      (should (string-prefix-p (format "%s not given to ada: " one) (car said)))
      (should-not (agent-workspace-agents project))
      (should-not (agent-workspace-test-dispatch--worktrees project))
      (should-not (agent-workspace--name-left-p project "ada"))
      (should (equal (agent-workspace-test-dispatch--holder project one) '("in_progress" . "zed"))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-left-while-its-issue-is-claimed ()
  "Made for an issue, then put to sleep, killed, killed and woken, or
forgotten while bd claims it: the issue open and nobody's again, no message
sent; its worktree there, on its own branch, or nothing of it, forgotten."
  (agent-workspace-test-dispatch--unblocked "unblocked-left"
    (pcase-dolist (`(,name ,leave ,state)
                   `(("ada" agent-workspace-sleep asleep)
                     ("ken" agent-workspace-kill home)
                     ("liz" ,(lambda (agent) (agent-workspace-kill agent) (agent-workspace-wake agent)) desk)
                     ("bob" ,(lambda (agent) (agent-workspace-forget agent 'remove)) home)))
      (let ((one (agent-workspace-test-dispatch--lib-issue project "the lexer")) (said nil) agent)
        (agent-workspace-test-dispatch--second
          (setq agent (agent-workspace-create :role "builder" :name name :issue one :issue-title "the lexer"
                                              :then (lambda (_agent why) (push why said))))
          (funcall leave agent)
          (should (agent-workspace-test-dispatch--wait (lambda () said) 20))
          (should-not waited))
        (should (equal said (if (equal name "bob") '(left) '(nil))))
        (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state agent) state)) 20))
        (should (agent-workspace-test-dispatch--wait
                 (lambda () (equal (agent-workspace-test-dispatch--holder project one) '("open"))) 20))
        (should-not (agent-workspace-agent-issue agent))
        (should-not (agent-workspace-test-dispatch--prompts name))
        (unless (equal name "bob")
          (should (equal (agent-workspace-agent-branch agent) (concat "agent/" name))))))
    ;; What's his goes in the background: git may still be at it once bd has
    ;; given his issue back (a busy machine).
    (should (agent-workspace-test-dispatch--wait (lambda () (not (agent-workspace--name-left-p project "bob"))) 20))
    (should (equal (agent-workspace-test-dispatch--worktrees project) '("ada" "ken" "liz")))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-a-crew ()
  "A crew file's agents: all in the crew at once, in order, each started once
its worktree is there; what was made said once, at the end."
  (agent-workspace-test-dispatch--unblocked "unblocked-crew"
    (let ((said nil) (result nil))
      (cl-letf* ((post (symbol-function 'agent-workspace-room-post))
                 ((symbol-function 'agent-workspace-room-post)
                  (lambda (project &rest entry)
                    (when (string-prefix-p "crew trio" (or (plist-get entry :text) "")) (push (plist-get entry :text) said))
                    (apply post project entry))))
        (agent-workspace-test-dispatch--both-slow
          (let* ((now (quick (lambda () (agent-workspace-crew-make project "trio" (lambda (made) (setq result made))))))
                 (roles (lambda (agents) (mapcar #'agent-workspace-agent-role agents))))
            (should (equal (funcall roles (car now)) '(nil nil nil)))
            (should (equal (agent-workspace-agents project) (car now)))
            (should-not result)
            (should-not said)
            (should (agent-workspace-test-dispatch--wait (lambda () result) 20))
            (should (equal result (list (car now) nil (car said))))
            (should (= (length said) 1))
            (agent-workspace-test-dispatch--all-in (car now) 'desk 20)
            (should (equal (agent-workspace-agents project) (car now)))))
        ;; One of two not made: the other is, it's said why.
        (dolist (agent (seq-take (agent-workspace-agents project) 2))
          (agent-workspace-forget agent 'remove))
        (setq result nil)
        (let ((names '("max" "eve")))
          (write-region "" nil (expand-file-name ".agent-shell/worktrees/max" project) nil 'silent)
          (cl-letf (((symbol-function 'agent-workspace-pool-name) (lambda (&rest _) (pop names))))
            (agent-workspace-crew-make project "trio" (lambda (made) (setq result made))))
          (should (agent-workspace-test-dispatch--wait (lambda () result) 20))
          (should (= (length (car result)) 1))
          (should (equal (cdr (agent-workspace-agents project)) (car result)))
          (should (string-prefix-p (format-message "max's worktree: ") (cdar (nth 1 result))))
          (should (string-search "worker not made: " (nth 2 result))))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-restored ()
  "A crew started again whose worktrees are gone: its agents in order, each
started once its own is there; one that can't be made: stuck, saying why."
  (agent-workspace-test-dispatch--unblocked "unblocked-restored"
    (mapc #'agent-workspace-test-dispatch--create '("ada" "ken" "liz"))
    (agent-workspace-crew-save project)
    (agent-workspace-close project)
    (dolist (name '("ada" "ken" "liz"))
      (agent-workspace-test-dispatch--run "git" "worktree" "remove" "--force" "--force"
                                       (concat ".agent-shell/worktrees/" name)))
    (write-region "" nil (expand-file-name ".agent-shell/worktrees/ken" project) nil 'silent)
    (agent-workspace-test-dispatch--both-slow
      (should (quick (lambda () (agent-workspace--crew-start project))))
      (let ((agents (agent-workspace-agents project)))
        (should (equal (mapcar #'agent-workspace-agent-name agents) '("ada" "ken" "liz")))
        (agent-workspace-test-dispatch--all-in (list (car agents) (nth 2 agents)) 'desk 20)
        (agent-workspace-test-dispatch--all-in (list (cadr agents)) 'stuck 20)
        (should (string-prefix-p "its worktree: " (agent-workspace-agent-error (cadr agents))))
        (should (equal (agent-workspace-agents project) agents))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-started-again ()
  "Started again holding an issue in a flow: its old session gone, waking,
its line saying it waits for bd, then one new session, told its step.
Started again meanwhile: once.  Put to sleep meanwhile: not started; woken:
then it is."
  (agent-workspace-test-dispatch--unblocked "unblocked-again"
    (pcase-let ((`(,ada . ,_) (agent-workspace-test-dispatch--held project "ada" "the lexer"))
                (agent-workspace--giving-slow 0.3)
                (told nil) (started nil))
      (cl-letf* ((context (symbol-function 'agent-workspace--flow-context))
                 ((symbol-function 'agent-workspace--flow-context)
                  (lambda (agent) (car (push (funcall context agent) told)))))
        (agent-workspace-test-dispatch--both-slow
          (cl-flet ((again () (quick (lambda () (agent-workspace-restart ada nil (lambda (agent) (push agent started)))))))
            (should-not (again))
            (should (equal (agent-workspace-state-text ada) "waking up"))
            (should (agent-workspace-test-dispatch--wait
                     (lambda () (equal (agent-workspace-state-text ada) "waking up: waiting for bd")) 10))
            (again)
            (agent-workspace-test-dispatch--all-in (list ada) 'desk 20)
            (should (equal started (list ada)))
            (should (= (length told) 1))
            (should (string-search "It's in the flow check, at its step work" (car told)))
            (should (equal (agent-workspace-state-text ada) "at the desk"))
            (again)
            (agent-workspace-sleep ada)
            (agent-workspace-test-dispatch--sleep 2.5)
            (should (eq (agent-workspace-agent-state ada) 'asleep))
            (should (= (length told) 1))
            (agent-workspace-wake ada)
            (agent-workspace-test-dispatch--all-in (list ada) 'desk 20)
            (should (= (length told) 2))))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-sent-while-it-starts-again ()
  "Started again holding an issue, bd not answered yet: what it's sent, by its
name and to #all, kept, then got once each, in order, in its new session.  Put
to sleep before: not sent, said in its room.  Started again anew: still got."
  (agent-workspace-test-dispatch--unblocked "unblocked-sent"
    (pcase-let* ((`(,ada . ,_) (agent-workspace-test-dispatch--held project "ada" "the lexer"))
                 (before (length (agent-workspace-test-dispatch--sessions "ada")))
                 (got (lambda (text)
                        (seq-count (lambda (prompt) (string-search text prompt))
                                   (agent-workspace-test-dispatch--prompts "ada")))))
      (agent-workspace-test-dispatch--both-slow
        (quick (lambda ()
                 (agent-workspace-restart ada)
                 (should (eq (agent-workspace-send ada "hello one" :submit t) 'sent))
                 (pcase-let ((`(,agents . ,message) (agent-workspace-recipients project "#all hello two")))
                   (should (equal agents (list ada)))
                   (agent-workspace-send ada message :submit t))
                 ;; Again: asked anew, what it was sent kept.
                 (agent-workspace-restart ada)))
        (should (agent-workspace-test-dispatch--wait (lambda () (> (funcall got "hello two") 0)) 30))
        (agent-workspace-test-dispatch--sleep 0.5)
        (should (= (funcall got "hello one") 1))
        (should (= (funcall got "hello two") 1))
        (let ((sessions (agent-workspace-test-dispatch--sessions "ada")))
          (should (= (length sessions) (1+ before)))
          (should (string-search "hello one" (caar (last sessions)))))
        (quick (lambda ()
                 (agent-workspace-restart ada)
                 (agent-workspace-send ada "hello three" :submit t)
                 (agent-workspace-sleep ada)))
        (should (agent-workspace-test-dispatch--wait
                 (lambda () (agent-workspace-test-dispatch--room-said project "ada" "didn't get \"hello three\": ada is asleep"))
                 10))
        (agent-workspace-test-dispatch--sleep 2.5)
        (should (eq (agent-workspace-agent-state ada) 'asleep))
        (should (= (funcall got "hello three") 0))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-given-while-it-starts-again ()
  "Started again holding an issue, bd not answered yet: another given it is
its, sent once.  Put to sleep before: not given, the
issue open and nobody's again."
  (agent-workspace-test-dispatch--unblocked "unblocked-given-again"
    (pcase-let ((`(,ada . ,_) (agent-workspace-test-dispatch--held project "ada" "the lexer"))
                (two (agent-workspace-test-dispatch--lib-issue project "the parser"))
                (three (agent-workspace-test-dispatch--lib-issue project "the printer"))
                (before (length (agent-workspace-test-dispatch--sessions "ada"))))
      (agent-workspace-test-dispatch--both-slow
        (agent-workspace-restart ada)
        (should (equal (funcall (agent-workspace-test-dispatch--ask ada two "the parser")) '(sent nil)))
        (should (equal (agent-workspace-agent-issue ada) two))
        (should (agent-workspace--issue-branch-p (agent-workspace-agent-branch ada) two))
        (let ((mine (lambda ()
                      (seq-count (lambda (prompt) (string-prefix-p (format "Work on %s: " two) prompt))
                                 (agent-workspace-test-dispatch--prompts "ada")))))
          (should (agent-workspace-test-dispatch--wait (lambda () (> (funcall mine) 0)) 30))
          (should (= (funcall mine) 1)))
        ;; A worker's session is its issue's: the first's, then the other's.
        (should (= (length (agent-workspace-test-dispatch--sessions "ada")) (+ before 2)))
        (agent-workspace-test-dispatch--stop-turn ada)
        (agent-workspace-restart ada)
        (let ((outcome (agent-workspace-test-dispatch--ask ada three "the printer")))
          (agent-workspace-sleep ada)
          (should (equal (funcall outcome) (list nil (format-message "%s not given to ada: it's asleep now" three)))))
        (should (agent-workspace-test-dispatch--wait
                 (lambda () (equal (agent-workspace-test-dispatch--holder project three) '("open"))) 20))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-given-before-it-starts-again ()
  "An issue given to an agent at work, for its turn's end, and the agent
started again before that, bd asked first: it gets the issue all the same."
  (agent-workspace-test-dispatch--unblocked "unblocked-given-before"
    (let ((one (agent-workspace-test-dispatch--lib-issue project "the lexer"))
          (two (agent-workspace-test-dispatch--lib-issue project "the parser"))
          (ada (agent-workspace-test-dispatch--create "ada")))
      (agent-workspace-give-issue ada one "the lexer" "task")
      (agent-workspace-test-dispatch--all-in (list ada) 'working 20)
      ;; Its branch opens as its next turn starts: git waited for then.
      (agent-workspace-test-dispatch--second
        (should (equal (funcall (agent-workspace-test-dispatch--ask ada two "the parser")) '(queued nil)))
        (agent-workspace-restart ada)
        (should (agent-workspace-test-dispatch--wait
                 (lambda () (seq-some (lambda (prompt) (string-prefix-p (format "Work on %s: " two) prompt))
                                      (agent-workspace-test-dispatch--prompts "ada")))
                 30))
        (should (equal (agent-workspace-agent-issue ada) two))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-event-and-pause-while-it-starts-again ()
  "Started again holding an issue, bd not answered yet: an event you send it
now is queued until its session is there, then given, once.  The crew paused
at once: what it was sent is kept for Resume, not said lost."
  (agent-workspace-test-dispatch--unblocked "unblocked-event"
    (pcase-let ((`(,ada . ,_) (agent-workspace-test-dispatch--held project "ada" "the lexer"))
                (agent-workspace-outside-events t))
      (agent-workspace-test-dispatch--both-slow
        (agent-workspace-restart ada)
        (let ((id (plist-get (car (agent-workspace-inbox-add project "ada" "build 12 failed" :from "ci")) :id)))
          (quick (lambda () (agent-workspace-inbox-send-now project id)))
          (should (agent-workspace--inbox-event project id))
          (should (agent-workspace-test-dispatch--wait
                   (lambda () (seq-some (lambda (prompt) (string-search "build 12 failed" prompt))
                                        (agent-workspace-test-dispatch--prompts "ada")))
                   30))
          (agent-workspace-test-dispatch--sleep 0.5)
          (should-not (agent-workspace--inbox-event project id))
          (should (= (seq-count (lambda (prompt) (string-search "build 12 failed" prompt))
                                (agent-workspace-test-dispatch--prompts "ada"))
                     1)))
        (agent-workspace-restart ada)
        (agent-workspace-send ada "hello" :submit t)
        (agent-workspace-crew-pause project :now t)
        (should (equal (plist-get (agent-workspace--pause-entry ada) :queued) '("hello")))
        (agent-workspace-test-dispatch--sleep 0.5)
        (should-not (agent-workspace-test-dispatch--room-said project "ada" "didn't get"))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-started-again-your-focus-stays ()
  "r in the app, the agent's session selected, bd asked first: its pane stays
selected meanwhile, and shows its new session once it's there.  In another
agent's session: that one, your cursor and what you typed there."
  (agent-workspace-test-dispatch--unblocked "unblocked-focus"
    (pcase-let ((`(,ada . ,_) (agent-workspace-test-dispatch--held project "ada" "the lexer"))
                (ken (agent-workspace-test-dispatch--create "ken")))
      (agent-workspace-test-frame-size 220 40)
      (agent-workspace-open t)
      (agent-workspace-select ada t)
      (select-window (get-buffer-window (agent-workspace-agent-buffer ada)))
      (agent-workspace-test-dispatch--both-slow
        (cl-flet ((mine () (eq (agent-workspace--window-agent (selected-window)) ada))
                  (started ()
                    (should (agent-workspace-test-dispatch--wait
                             (lambda () (and (agent-workspace-live-p ada)
                                             (eq (agent-workspace-agent-state ada) 'desk)))
                             30))
                    (agent-workspace-test-dispatch--sleep 0.5)))
          (quick (lambda () (agent-workspace-restart-here)))
          (agent-workspace-test-dispatch--sleep 0.5)
          (should-not (agent-workspace-live-p ada))
          (should (mine))
          (started)
          (should (mine))
          (should (eq (window-buffer (selected-window)) (agent-workspace-agent-buffer ada)))
          (agent-workspace-select ken t)
          (select-window (get-buffer-window (agent-workspace-agent-buffer ken)))
          (set-buffer (agent-workspace-agent-buffer ken))
          (goto-char (point-max))
          (insert "half a thought")
          (backward-char 4)
          (let ((at (point)))
            (agent-workspace-restart ada)
            (started)
            (should (eq (window-buffer (selected-window)) (agent-workspace-agent-buffer ken)))
            (should (= (window-point (selected-window)) at))
            (should (string-suffix-p "half a thought" (with-current-buffer (agent-workspace-agent-buffer ken)
                                                        (buffer-string))))))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-resumed ()
  "Resume, an agent interrupted on its issue: the crew paused until bd has
answered, then it goes on, told its step.  Resumed again meanwhile: refused.
Paused again meanwhile: not resumed, said."
  (agent-workspace-test-dispatch--unblocked "unblocked-resumed"
    (let ((one (agent-workspace-test-dispatch--lib-issue project "the lexer"))
          (ada (agent-workspace-test-dispatch--create "ada"))
          (said nil))
      (agent-workspace-give-issue ada one "the lexer" "task")
      (agent-workspace-test-dispatch--all-in (list ada) 'working 20)
      (agent-workspace-crew-pause project :now t)
      (agent-workspace-test-dispatch--all-in (list ada) 'asleep 20)
      (agent-workspace-test-dispatch--both-slow
        (cl-flet ((resume () (quick (lambda ()
                                      (agent-workspace-crew-resume project nil (lambda (&rest how) (push how said)))))))
          (resume)
          (should (agent-workspace-paused-p project))
          (should (equal (cadr (should-error (resume) :type 'user-error)) "The crew is being resumed already"))
          (agent-workspace-crew-pause project)
          (should (agent-workspace-test-dispatch--wait (lambda () said) 20))
          (should (equal said '((nil "The crew was paused again, or closed"))))
          (should (agent-workspace-paused-p project))
          (should (eq (agent-workspace-agent-state ada) 'asleep))
          (setq said nil)
          (resume)
          (should (agent-workspace-test-dispatch--wait (lambda () said) 20))
          (should (equal said '((("ada") nil))))
          (should-not (agent-workspace-paused-p project))
          (should (agent-workspace-test-dispatch--wait
                   (lambda () (= (length (agent-workspace-test-dispatch--prompts "ada")) 2)) 20))
          (should (string-search "It's in the flow check, at its step work"
                                 (cadr (agent-workspace-test-dispatch--prompts "ada")))))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-a-stuck-loop-on-again ()
  "A stuck agent's loop turned on again: bd asked in the background what its
issue is; its still, it goes on with it; no longer, it takes the next one."
  (agent-workspace-test-dispatch--unblocked "unblocked-stuck"
    (pcase-let ((`(,ada . ,one) (agent-workspace-test-dispatch--held project "ada" "the lexer"))
                (agent-workspace--giving-slow 0.3))
      (cl-flet ((stuck ()
                  (setf (agent-workspace-agent-loop ada) t)
                  (agent-workspace--dispatch-put ada :stopped t)
                  (agent-workspace--set-state ada 'stuck)))
        (stuck)
        (agent-workspace-test-dispatch--second
          (quick (lambda () (agent-workspace-loop-set ada t)))
          (should (agent-workspace-test-dispatch--wait
                   (lambda () (equal (agent-workspace-state-text ada) (format "stuck on %s: waiting for bd" one))) 10))
          (should (agent-workspace-test-dispatch--wait
                   (lambda () (= (length (agent-workspace-test-dispatch--prompts "ada")) 2)) 20))
          (should-not waited)
          (should (= (asked "show" one) 1)))
        (setf (agent-workspace-agent-loop ada) nil)
        (agent-workspace-test-dispatch--stop-turn ada)
        (agent-workspace-test-dispatch--bd "ada" "close" one)
        (let ((two (agent-workspace-test-dispatch--lib-issue project "the parser")))
          (stuck)
          (agent-workspace-loop-set ada t)
          (should (agent-workspace-test-dispatch--wait
                   (lambda () (equal (agent-workspace-agent-issue ada) two)) 20)))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-given-its-branch-opened ()
  "An issue given whose library's worktree takes a second: given in the
background, by you and by the coordinator, its line saying what it waits for."
  (agent-workspace-test-dispatch--unblocked "unblocked-given"
    (let ((one (agent-workspace-test-dispatch--lib-issue project "the lexer"))
          (ada (agent-workspace-test-dispatch--create "ada"))
          (ken (agent-workspace-test-dispatch--create "ken"))
          (agent-workspace--giving-slow 0.3))
      (agent-workspace-test-dispatch--both-slow
        (let ((outcome (agent-workspace-test-dispatch--ask ada one "the lexer")))
          (should (agent-workspace-test-dispatch--wait
                   (lambda () (equal (agent-workspace-state-text ada) (format "being given %s: opening its branch" one)))
                   10))
          (should (equal (funcall outcome) '(sent nil))))
        (should (= (length (agent-workspace-agent-repositories ada)) 1))
        ;; No builder busy then: ken's the pool's last place.
        (agent-workspace-test-dispatch--stop-turn ada)
        (agent-workspace-test-dispatch--bd "ada" "close" one)
        (agent-workspace--note-issue ada nil)
        (let ((two (agent-workspace-test-dispatch--lib-issue project "the parser")))
          (agent-workspace-loop-set ken t)
          (should (agent-workspace-test-dispatch--wait (lambda () (agent-workspace-test-dispatch--prompts "ken")) 20))
          (should (equal (agent-workspace-agent-issue ken) two))
          (should (= (length (agent-workspace-agent-repositories ken)) 1)))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-left-while-its-branch-opens ()
  "Put to sleep, killed or forgotten while its issue's branch opens: not given,
the issue open and nobody's again, its worktree back at rest, the library's
gone.  A message sent meanwhile: worked on where it was, the issue after."
  (agent-workspace-test-dispatch--unblocked "unblocked-opening"
    (cl-flet ((opening (agent) (should (agent-workspace-test-dispatch--wait
                                        (lambda () (agent-workspace--opening-p agent)) 10))))
      (pcase-dolist (`(,name . ,leave)
                     `(("ada" . agent-workspace-sleep) ("ken" . agent-workspace-kill)
                       ("liz" . ,(lambda (agent) (agent-workspace-forget agent 'remove)))))
        (let ((one (agent-workspace-test-dispatch--lib-issue project "the lexer"))
              (agent (agent-workspace-test-dispatch--create name)))
          (agent-workspace-test-with-slow-git 1
            (let ((outcome (agent-workspace-test-dispatch--ask agent one "the lexer")))
              (opening agent)
              (funcall leave agent)
              (should-not (car (funcall outcome)))))
          (agent-workspace-test-settled)
          (should (agent-workspace-test-dispatch--wait
                   (lambda () (equal (agent-workspace-test-dispatch--holder project one) '("open"))) 20))
          (should (agent-workspace-test-dispatch--wait (lambda () (not (agent-workspace--opening-p agent))) 10))
          (should-not (agent-workspace-agent-issue agent))
          (if (equal name "liz")
              (should-not (agent-workspace--name-left-p project "liz"))
            (should (equal (agent-workspace--worktree-head (agent-workspace-agent-worktree agent))
                           (concat "agent/" name))))
          (should-not (agent-workspace-agent-repositories agent))
          (should-not (agent-workspace-test-dispatch--prompts name))))
      (let ((one (agent-workspace-test-dispatch--lib-issue project "the lexer"))
            (bob (agent-workspace-test-dispatch--create "bob")))
        (agent-workspace-test-with-slow-git 1
          (let ((outcome (agent-workspace-test-dispatch--ask bob one "the lexer")))
            (opening bob)
            (agent-workspace-send bob "look around" :submit t)
            (should (string-prefix-p "look" (agent-workspace-agent-branch bob)))
            (should (car (funcall outcome)))))
        (should (agent-workspace-test-dispatch--wait
                 (lambda () (= (length (agent-workspace-test-dispatch--prompts "bob")) 2)) 20))
        (should (equal (agent-workspace-agent-issue bob) one))
        (should (agent-workspace--issue-branch-p (agent-workspace-agent-branch bob) one))))))

(ert-deftest agent-workspace-coordinator-dispatch/unblocked-new-says-how-it-went ()
  "bin/agent-workspace new: answered later, once its session started, or with
why it wasn't made; never before."
  (agent-workspace-test-dispatch--unblocked "unblocked-new"
    (cl-flet ((request (name)
                (let ((dir (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "awl-new-") t))))
                  (write-region (format "new\n%s\n" project) nil (expand-file-name "request" dir) nil 'silent)
                  (write-region (format "{\"role\":\"builder\",\"name\":\"%s\"}" name) nil
                                (expand-file-name "payload" dir) nil 'silent)
                  (should (eq (quick (lambda () (agent-workspace-request dir))) 'later))
                  (expand-file-name "reply" dir)))
              (reply (file)
                (should-not (file-exists-p file))
                (should (agent-workspace-test-dispatch--wait (lambda () (file-exists-p file)) 20))
                (json-parse-string (with-temp-buffer (insert-file-contents file) (buffer-string))
                                   :object-type 'plist :false-object nil)))
      (agent-workspace-test-dispatch--both-slow
        (let ((said (reply (request "ada"))))
          (should (eq (plist-get said :ok) t))
          (should (equal (plist-get said :branch) "agent/ada"))
          (should (agent-workspace-agent-buffer (agent-workspace-agent "ada" project))))
        (write-region "" nil (expand-file-name ".agent-shell/worktrees/ken" project) nil 'silent)
        (let ((said (reply (request "ken"))))
          (should-not (plist-get said :ok))
          (should (string-prefix-p (format-message "ken's worktree: ") (plist-get said :error))))
        (should-not (agent-workspace-agent "ken" project))))))

;; ====== THE STARTER MONITORS ======

(ert-deftest agent-workspace-coordinator-dispatch/the-starter-monitors-still-fire ()
  "The starter monitors as they ship, on a crew the coordinator gives issues:
the lead, idle 10 minutes, started again, fresh; ada, stalled 20 minutes on
the issue it gave her, reported to the lead; then, her issue done, waiting 5
minutes on a command she left running, asked to stop it, the next issue not
given meanwhile.  At rest, she gets it."
  (agent-workspace-test-dispatch--with-crew "starters"
    (let* ((agent-workspace-starter-monitors-directory agent-workspace-test-starter-monitors)
           (agent-workspace-agents-talk t)
           (one (agent-workspace-test-dispatch--issue project "hold: one" "build" 1))
           (ada (agent-workspace-test-dispatch--create "ada"))
           (max (agent-workspace-create :role "lead" :name "max" :kind 'mock))
           (sent nil) (restarted nil))
      (agent-workspace-test-dispatch--all-in (list max) 'desk 20)
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-dispatch--all-in (list ada) 'working 20)
      (should (equal (agent-workspace-agent-issue ada) one))
      ;; Its last turn, in the session it has.
      (agent-workspace-send max "hello" :submit t)
      (should (agent-workspace-test-dispatch--wait
               (lambda () (and (gethash max agent-workspace--turn-ends) (memq (agent-workspace-agent-state max) '(done desk))
                               (agent-workspace--at-rest-p max)))
               20))
      (cl-flet ((look (minutes)
                  (setq sent nil restarted nil)
                  (cl-letf (((symbol-function 'agent-workspace-send)
                             (lambda (agent text &rest _) (push (cons (agent-workspace-agent-name agent) text) sent) 'sent))
                            ((symbol-function 'agent-workspace-restart)
                             (lambda (agent &rest _) (push (agent-workspace-agent-name agent) restarted)
                               (agent-workspace-agent-buffer agent))))
                    (agent-workspace--monitors-run project (+ (float-time) (* 60 minutes))))))
        (agent-workspace--monitors-start project)
        (look 9)
        (should-not (or sent restarted))
        (look 11)
        (should (equal restarted '("max")))
        (should-not sent)
        (look 21)
        (should (equal (mapcar #'car sent) '("max")))
        (should (string-prefix-p "Monitor stuck-on-issue: an agent has stalled (below)." (cdar sent)))
        ;; Its issue done, a command of its left running.
        (agent-workspace-test-dispatch--stop-turn ada)
        (agent-workspace-test-dispatch--bd "ada" "close" one)
        (agent-workspace--note-issue ada nil)
        (puthash ada (list :commands 1 :subagents nil :after 'desk :since (float-time)) agent-workspace--background)
        (agent-workspace--set-state ada 'waiting)
        (let ((two (agent-workspace-test-dispatch--issue project "hold: two" "build" 1)))
          (agent-workspace-test-dispatch--changed project ada)
          (should (equal (agent-workspace-test-dispatch--holder project two) '("open")))
          (look 6)
          (should (equal (mapcar #'car sent) '("ada")))
          (should (string-prefix-p "Monitor stuck-on-leftover: your turn is over" (cdar sent)))
          (remhash ada agent-workspace--background)
          (agent-workspace--set-state ada 'desk)
          (should (agent-workspace-test-dispatch--wait
                   (lambda () (equal (agent-workspace-agent-issue ada) two)) 20)))))))

(provide 'agent-workspace-coordinator-dispatch-tests)

;;; agent-workspace-coordinator-dispatch-tests.el ends here
