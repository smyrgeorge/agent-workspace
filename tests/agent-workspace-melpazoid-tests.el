;;; agent-workspace-melpazoid-tests.el --- Tests for Agent workspace: make melpazoid  -*- lexical-binding: t; -*-

;;; Commentary:

;; scripts/melpazoid.sh, on a throwaway Agent UI and melpazoid, with stand-ins
;; for Docker, python3 (its server only waits to be stopped) and tar: the tar
;; Agent UI is installed from in melpazoid's image has the package's files
;; alone, on macOS too, whose tar adds an entry for a file's extended
;; attributes.

;;; Code:

(require 'agent-workspace-test-helper)

(defconst agent-workspace-test-melpazoid--tar "#!/bin/sh
# macOS's tar, stood in for, each file with an extended attribute: its
# entries' names in $ENTRIES, a ._NAME before each unless COPYFILE_DISABLE.
find \"$3\" | LC_ALL=C sort | while read -r file; do
  [ -n \"${COPYFILE_DISABLE+set}\" ] || echo \"$(dirname \"$file\")/._$(basename \"$file\")\"
  echo \"$file\"
done >\"$ENTRIES\"
: >\"$2\"
"
  "The stand-in for tar.")

(defun agent-workspace-test-melpazoid--write (file text &optional program)
  "Write TEXT to FILE, its folder made.  PROGRAM: it can be run."
  (make-directory (file-name-directory file) t)
  (with-temp-file file (insert text))
  (when program (set-file-modes file #o755)))

(ert-deftest agent-workspace-melpazoid/agent-ui-s-tar-has-its-files-alone ()
  "Agent UI's tar starts with the package's folder, and has no ._ entry.
With one first, package.el can't install it in melpazoid's image."
  (let* ((dir (file-name-as-directory
               (make-temp-file (expand-file-name "melpazoid-" agent-workspace-test-tmp) t)))
         (entries (expand-file-name "entries" dir))
         (process-environment
          (append (list (concat "PATH=" (expand-file-name "bin" dir) path-separator (getenv "PATH"))
                        (concat "AGENT_UI=" (expand-file-name "agent-ui" dir))
                        (concat "MELPAZOID=" (expand-file-name "melpazoid" dir))
                        (concat "ENTRIES=" entries)
                        "COPYFILE_DISABLE" "DOCKER")
                  process-environment)))
    (pcase-dolist (`(,name ,text ,program)
                   `(("bin/tar" ,agent-workspace-test-melpazoid--tar t)
                     ("bin/docker" "#!/bin/sh\n" t)
                     ("bin/python3" "#!/bin/sh\n[ \"$2\" != http.server ] || exec sleep 60\n" t)
                     ("agent-ui/agent-ui.el"
                      ";; Version: 1.2.3\n;; Package-Requires: ((emacs \"29.1\"))\n")
                     ("agent-ui/bin/agent-ui" "#!/bin/sh\n" t)
                     ("melpazoid/Makefile" "")
                     ("melpazoid/melpazoid/melpazoid.py" "")
                     ("melpazoid/docker/Dockerfile" "RUN emacs --script $WORKSPACE/_requirements.el\n")))
      (agent-workspace-test-melpazoid--write (expand-file-name name dir) text program))
    (with-temp-buffer
      (let ((status (call-process "bash" nil t nil
                                  (expand-file-name "scripts/melpazoid.sh" agent-workspace-test-root))))
        (ert-info ((buffer-string)) (should (equal status 0)))))
    (should (equal (with-temp-buffer
                     (insert-file-contents entries)
                     (split-string (buffer-string) "\n" t))
                   '("agent-ui-1.2.3" "agent-ui-1.2.3/agent-ui-pkg.el" "agent-ui-1.2.3/agent-ui.el"
                     "agent-ui-1.2.3/bin" "agent-ui-1.2.3/bin/agent-ui")))))

(provide 'agent-workspace-melpazoid-tests)
;;; agent-workspace-melpazoid-tests.el ends here
