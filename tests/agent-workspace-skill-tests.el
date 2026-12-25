;;; agent-workspace-skill-tests.el --- Tests for Agent workspace: its skill  -*- lexical-binding: t; -*-

;;; Commentary:

;; skills/agent-workspace: its SKILL.md and references (every file, heading,
;; command, option and symbol they name there is), the role, crew, monitor
;; and flows in them read without a problem, the line every agent is told,
;; the rules that let it read them, the starters that point to it, and its
;; folder in every install recipe.

;;; Code:

(require 'agent-workspace-test-helper)

(defconst agent-workspace-test-skill--dir (expand-file-name "skills/agent-workspace/" agent-workspace-test-root)
  "The skill's folder.")

(defun agent-workspace-test-skill--text (file)
  "FILE's text."
  (with-temp-buffer (insert-file-contents file) (buffer-string)))

(defun agent-workspace-test-skill--files ()
  "The skill's files: SKILL.md and its references."
  (directory-files-recursively agent-workspace-test-skill--dir "\\.md\\'"))

(defun agent-workspace-test-skill--all (regexp text)
  "The first group of each match of REGEXP in TEXT, each once."
  (let ((start 0) found)
    (while (string-match regexp text start)
      (setq start (match-end 0))
      (push (match-string 1 text) found))
    (delete-dups (nreverse found))))

(defun agent-workspace-test-skill--blocks (language)
  "Every LANGUAGE code block of the skill's files."
  (mapcan (lambda (file)
            (agent-workspace-test-skill--all (concat "^```" language "\n\\(\\(?:.*\n\\)*?\\)```$")
                                             (agent-workspace-test-skill--text file)))
          (agent-workspace-test-skill--files)))

(defun agent-workspace-test-skill--anchors (file)
  "The anchors of FILE's headings, as GitHub makes them."
  (mapcar (lambda (heading)
            (replace-regexp-in-string " " "-" (replace-regexp-in-string "[^a-z0-9 _-]" "" (downcase heading))))
          (agent-workspace-test-skill--all "^#+ \\(.*\\)$" (agent-workspace-test-skill--text file))))

(ert-deftest agent-workspace-skill/its-files ()
  "Its front matter; a short core; every reference there and named by it;
every link of its files to a file there is, at a heading there is."
  (let ((core (agent-workspace-test-skill--text agent-workspace-skill)))
    (should (equal agent-workspace-skill (expand-file-name "SKILL.md" agent-workspace-test-skill--dir)))
    (should (string-prefix-p "---\nname: agent-workspace\ndescription: >-\n" core))
    (should (< (string-bytes core) 12000))
    (should (equal (sort (agent-workspace-test-skill--all "(references/\\([a-z-]+\\.md\\))" core) #'string<)
                   (directory-files (expand-file-name "references" agent-workspace-test-skill--dir) nil "\\.md\\'"))))
  (let ((checked 0))
    (dolist (file (agent-workspace-test-skill--files))
      (dolist (link (agent-workspace-test-skill--all "\\](\\([^)]+\\))" (agent-workspace-test-skill--text file)))
        (unless (string-prefix-p "https://" link)
          (pcase-let* ((`(,path ,anchor) (split-string link "#"))
                       (target (if (string-empty-p path) file (expand-file-name path (file-name-directory file)))))
            (ert-info ((format "%s: %s" (file-name-nondirectory file) link))
              (should (file-exists-p target))
              (when anchor (should (member anchor (agent-workspace-test-skill--anchors target)))))
            (cl-incf checked)))))
    (should (> checked 10))))

(ert-deftest agent-workspace-skill/its-commands ()
  "Every operation and option of agent-workspace it names is in the
command's usage; every option of bd's in bd's help; every symbol of the
package's it names, bound."
  (let* ((text (mapconcat #'agent-workspace-test-skill--text (agent-workspace-test-skill--files) "\n"))
         (help (lambda (&rest command)
                 (with-temp-buffer
                   (apply #'call-process (car command) nil t nil (cdr command))
                   (buffer-string))))
         (usage (funcall help agent-workspace-command "--help"))
         (operations (agent-workspace-test-skill--all "\\(?:^\\|`\\)agent-workspace \\([a-z-]+\\)" text))
         (bd (agent-workspace-test-skill--all "\\(?:^\\|[`(]\\)bd \\([a-z]+\\(?: add\\)?\\)" text)))
    (dolist (operation '("status" "flows" "send" "monitor" "monitors" "give" "crew" "done"))
      (should (member operation operations)))
    (dolist (operation operations)
      (ert-info (operation)
        (should (string-match-p (format "^ *agent-workspace %s\\_>" operation) usage))))
    (dolist (line (agent-workspace-test-skill--all "^\\(agent-workspace .*\\)$" text))
      (dolist (option (agent-workspace-test-skill--all " \\(--[a-z-]+\\)" line))
        (ert-info (line) (should (string-match-p (concat option "\\_>") usage)))))
    (should (member "create" bd))
    (dolist (command bd)
      (let ((said (apply help "bd" (append (split-string command) '("--help")))))
        (ert-info (command)
          (should (string-search (concat "bd " command) said))
          (dolist (used (agent-workspace-test-skill--all
                         (format "\\(?:^\\|[`(]\\)\\(bd %s [^`)\n]*\\(?:\\\\\n[^`\n]*\\)*\\)" command) text))
            (dolist (option (agent-workspace-test-skill--all " \\(--[a-z-]+\\)" used))
              (ert-info (used) (should (string-match-p (concat option "\\_>") said))))))))
    (dolist (name (agent-workspace-test-skill--all "[`(]\\(agent-workspace-[a-z-]+\\)" text))
      (ert-info (name) (should (or (fboundp (intern name)) (boundp (intern name)) (equal name "agent-workspace-monitor")))))))

(ert-deftest agent-workspace-skill/its-examples ()
  "The role, the crew and the monitor in it read without a problem; its
flows too, with Agent workflow; the reply it shows for a new issue is what
the command says of the flow it's for."
  (let* ((project (file-name-as-directory (agent-workspace-test-tmp-file "awsk/project")))
         (write (lambda (path text)
                  (let ((file (expand-file-name path project)))
                    (make-directory (file-name-directory file) t)
                    (write-region text nil file nil 'silent)
                    file)))
         (markdown (agent-workspace-test-skill--blocks "markdown")))
    (should (= (length markdown) 2))
    (pcase-let ((`(,role . ,problems)
                 (agent-workspace-role-read (funcall write ".agent-workspace/roles/tester.md" (car markdown)))))
      (should role)
      (should-not problems))
    (funcall write ".agent-workspace/crews/full.md" (cadr markdown))
    (should-not (agent-workspace-role-problems project))
    (dolist (monitor (agent-workspace-test-skill--blocks "elisp"))
      (let ((read (agent-workspace--monitor-read (funcall write ".agent-workspace/monitors/nudge.el" monitor))))
        (should (plist-get read :when))
        (should-not (plist-get read :error))
        (should-not (plist-get read :warnings))))
    (when (and (locate-library "agent-workflow") (locate-library "yaml"))
      (let ((agent-workspace--flows-cache (make-hash-table :test #'equal))
            (flows (agent-workspace-test-skill--blocks "yaml")))
        (should (= (length flows) 2))
        (dolist (flow flows)
          (string-match "^name: \\(.*\\)$" flow)
          (funcall write (format ".agent-workspace/flows/%s.yml" (match-string 1 flow)) flow))
        (should-not (agent-workspace-flow-problems project))
        (should (equal (mapcar #'car (agent-workspace-flows project)) '("change" "quick")))
        (should (equal (plist-get (cdr (assoc "build" (agent-workspace-flow-starts project "change"))) :labels)
                       '("build" "flow:change")))))
    (let* ((reply (json-parse-string (car (agent-workspace-test-skill--blocks "json"))
                                     :object-type 'plist :array-type 'list :null-object nil :false-object nil))
           (flow (car (plist-get reply :flows))))
      (agent-workspace-test-flows agent-workspace-test-flows--data
        (dolist (step (plist-get flow :steps))
          (let ((start (cdr (assoc (plist-get step :name) (agent-workspace-flow-starts "/p/" (plist-get flow :name))))))
            (should (equal (plist-get (plist-get step :start) :labels) (plist-get start :labels)))
            (should (equal (plist-get (plist-get step :start) :status) (plist-get start :status)))))))))

(ert-deftest agent-workspace-skill/every-agent-told ()
  "Every agent of a crew is told in one line where it is, and its part on
issues; nothing, and no rule to read it, in a package without it."
  (let* ((agent (agent-workspace--make-agent :name "ada" :role "builder" :project "/tmp/project/" :worktree "/tmp/project/w/"))
         (agent-workspace--starting agent)
         (agent-workspace-role-function (lambda (_project name) (list :name name)))
         (line (agent-workspace--skill-context agent)))
    (should-not (string-search "\n" line))
    (should (string-search agent-workspace-skill line))
    (should (string-search (expand-file-name "references/writing-issues.md" agent-workspace-test-skill--dir) line))
    (should (string-search line (agent-workspace-agent-context)))
    (let ((agent-workspace-skill "/nowhere/skills/agent-workspace/SKILL.md"))
      (should-not (agent-workspace--skill-context agent))
      (should-not (string-search "SKILL.md" (agent-workspace-agent-context)))
      (should (equal (length (agent-workspace--every-role-tools)) 1)))))

(ert-deftest agent-workspace-skill/read-without-asking ()
  "Every role may read the skill, the docs and the starters, where they are
and, a build folder's files being links, where those lead; ~/ for the home
folder, // for another path."
  (let* ((root (file-name-as-directory (file-truename (agent-workspace-test-tmp-file "awsk-links"))))
         (source (expand-file-name "source/skills/agent-workspace/SKILL.md" root))
         (built (expand-file-name "home/build/skills/agent-workspace/SKILL.md" root)))
    (when (file-exists-p root) (delete-directory root t))
    (dolist (file (list source built)) (make-directory (file-name-directory file) t))
    (write-region "" nil source nil 'silent)
    (make-symbolic-link source built)
    (let* ((process-environment (cons (concat "HOME=" (expand-file-name "home" root)) process-environment))
           (abbreviated-home-dir nil)
           (rules (let ((agent-workspace-skill built)) (agent-workspace--skill-tools))))
      (should (equal rules
                     (append '("Read(~/build/skills/**)" "Read(~/build/docs/**)" "Read(~/build/starters/**)")
                             (mapcar (lambda (name) (format "Read(/%ssource/%s/**)" root name))
                                     '("skills" "docs" "starters")))))
      ;; Not links: once.
      (should (= (length (let ((agent-workspace-skill source)) (agent-workspace--skill-tools))) 3))))
  (dolist (rule (agent-workspace--skill-tools))
    (should (member rule (plist-get (agent-workspace--session-rules nil) :tools)))))

(ert-deftest agent-workspace-skill/the-starters-that-file-issues ()
  "They point to its writing-issues.md, and repeat neither a flow's label
nor where the labels are listed."
  (dolist (name '("scribe" "planner" "triager" "lead" "investigator"))
    (ert-info (name)
      (let ((role (agent-workspace-test-skill--text
                   (expand-file-name (concat "starters/roles/" name ".md") agent-workspace-test-root))))
        (should (string-search "agent-workspace skill's writing-issues.md" role))
        (should-not (string-search "labels are listed above" role))
        (should-not (string-search "flow:" role))))))

(ert-deftest agent-workspace-skill/the-lead-moves-a-crew-to-flows ()
  "Its moving-to-flows.md is the starter lead's to follow, when asked only;
it has the draft, the questions, the ticket, the labels and the way back."
  (let ((lead (agent-workspace-test-skill--text (expand-file-name "starters/roles/lead.md" agent-workspace-test-root)))
        (steps (agent-workspace-test-skill--text
                (expand-file-name "references/moving-to-flows.md" agent-workspace-test-skill--dir))))
    (should (string-search "agent-workspace skill's moving-to-flows.md" lead))
    (should (string-search "Never offer or start it by yourself" lead))
    (should (file-exists-p (expand-file-name "references/moving-to-flows.md" agent-workspace-test-skill--dir)))
    (dolist (said '("agent-workspace flows draft" "bd history " "as a graph" "`hands-to` and `returns-to` stay in the role files"
                    "Never leave out an approval you found" "One commit" "## Going back"))
      (ert-info (said) (should (string-search said steps))))))

(ert-deftest agent-workspace-skill/in-every-recipe ()
  "Each recipe that names the package's folders has the skill's, and those
the skill points to."
  (let ((recipes 0))
    (dolist (file '("README.md" "docs/getting-started.md" "scripts/melpazoid.sh"))
      (dolist (folders (agent-workspace-test-skill--all
                        "agent-workspace\"[ \n]+:files (:defaults \\([^)]*\\))"
                        (agent-workspace-test-skill--text (expand-file-name file agent-workspace-test-root))))
        (cl-incf recipes)
        (dolist (folder '("bin" "skills" "docs" "starters"))
          (should (string-search (format "%S" folder) folders))
          (should (file-directory-p (expand-file-name folder agent-workspace-test-root))))))
    (should (>= recipes 3))))

(provide 'agent-workspace-skill-tests)

;;; agent-workspace-skill-tests.el ends here
