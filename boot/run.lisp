;;;; run.lisp -- `kiln run', `kiln path' and `kiln patch' where there is no shell to do them: on
;;;; Windows, under modus.  bin/kiln does run and path in bash, and patch with this file under SBCL.
;;;;
;;;;   modus [--core CORE] --script boot/run.lisp run NAME [ARG ...]     (bin/kiln.cmd)
;;;;   modus --script boot/run.lisp path [--bin]
;;;;   modus [--core CORE] --script boot/run.lisp patch [DIR]
;;;;   modus.exe --kiln run|path|patch ...                               (boot/kiln.lisp)
;;;;
;;;; RUN is WORKSPACE/NAME/bin/NAME: a Lisp script (`#!/usr/bin/env -S sbcl --script'), or
;;;; bin/NAME.lisp when there is no bin/NAME.  A bash launcher is refused: there is no bash.
;;;;
;;;; PATCH writes, for every local branch of every checkout of the org, the commits no remote has
;;;; as git format-patch does (cairn's): DIR/REPO/BRANCH/0001-....patch, for `git am' on a machine
;;;; that can push.  Remotes are as of the last fetch.
;;;;
;;;; Loading a program's systems takes seconds and a saved core starts in a quarter of one,
;;;; so on modus the first run saves a core holding the ASDF system NAME/cli (or NAME), and later
;;;; runs start in it (patch runs in cairn's).  The script itself is read every time.  A core
;;;; carries the size and date of each source file it was made from, and looks at them before it
;;;; runs anything: a changed file means a new core.

(require :asdf)

(defpackage "KILN-RUN" (:use "COMMON-LISP") (:export "RUN" "PATH" "PATCH" "MAIN" "ARGUMENTS"))
(in-package "KILN-RUN")

(defvar *core-of* nil "The program this core was made for; NIL outside one.")
(defvar *core-sources* nil "((NAMESTRING SIZE . DATE) ...): what this core was made from.")
(defvar *self* nil "This file.")
(setf *self* (namestring *load-truename*))

(defun complain (fmt &rest args)
  (finish-output)
  (format *error-output* "~&kiln: ~?~%" fmt args)
  (finish-output *error-output*))

(defun die (fmt &rest args)
  (apply #'complain fmt args)
  (uiop:quit 1))

(defun env (name)
  (let ((v (uiop:getenv name))) (and v (plusp (length v)) v)))

(defun windows-p () (let ((h (env "SystemRoot"))) (and h (find #\\ h) t)))

(defun dir-path (p) (uiop:ensure-directory-pathname (substitute #\/ #\\ (namestring p))))
(defun native (p)
  (let ((s (string-right-trim "/\\" (namestring p))))
    (if (windows-p) (substitute #\\ #\/ s) s)))
(defun under (dir fmt &rest args) (merge-pathnames (apply #'format nil fmt args) dir))

;;; modus's own calls, found when they are called, so that SBCL can read this file
(defun modus (name &rest args)
  (let ((f (and (find-package "MODUS-INT") (find-symbol name "MODUS-INT"))))
    (unless (and f (fboundp f)) (error "this Lisp has no ~a: kiln needs modus here" name))
    (apply f args)))

(defun modus-windows-p () (and (windows-p) (find-package "MODUS-INT") (find-symbol "W32-CALL*" "MODUS-INT") t))

;;; ---------------------------------------------------------------- the workspace

(defun default-workspace ()
  (dir-path (or (env "MODUS_LISP") (env "KILN_ROOT")
                (let ((d (pathname-directory *self*)))   ; WORKSPACE/kiln/boot/run.lisp
                  (make-pathname :name nil :type nil :defaults *self* :directory (butlast d 2))))))

(defun file-text (path)
  (with-open-file (s path :element-type '(unsigned-byte 8) :if-does-not-exist nil)
    (if (null s) ""
        (let ((b (make-array (file-length s) :element-type '(unsigned-byte 8))))
          (read-sequence b s)
          (map 'string #'code-char b)))))

(defun org-repo-p (dir)
  "Is DIR a checkout of one of the org's repositories, by its remotes?"
  (let ((config (file-text (under dir ".git/config"))) (org (or (env "MODUS_ORG") "modus-lisp")))
    (or (search (format nil "github.com/~a/" org) config)
        (search (format nil "github.com:~a/" org) config))))

(defun org-repos (ws)
  (sort (remove-if-not #'org-repo-p (directory (under ws "*/"))) #'string< :key #'namestring))

(defun repo-name (dir) (car (last (pathname-directory dir))))

(defun path (ws args)
  "The org's checkouts in WS (--bin: their bin directories), joined as this system joins paths."
  (let ((bin nil))
    (dolist (a args)
      (if (string= a "--bin") (setf bin t) (die "path: unknown argument ~a (kiln path [--bin])" a)))
    (let ((dirs (org-repos ws)))
      (when bin
        (setf dirs (remove-if-not #'probe-file (mapcar (lambda (d) (under d "bin/")) dirs))))
      (format t (if (windows-p) "~{~a~^;~}~%" "~{~a~^:~}~%") (mapcar #'native dirs)))))

;;; ------------------------------------------------------------------- Windows

(defun w32 (type fn &rest args) (apply #'modus "W32-CALL*" type fn args))

(defun self-exe ()
  (or (modus "%W32-MODULE-FILE-NAME") (die "Windows will not say where this modus.exe is")))

(defun octets (n) (make-array n :element-type '(unsigned-byte 8) :initial-element 0))
(defun put (v off n x) (dotimes (k n) (setf (aref v (+ off k)) (ldb (byte 8 (* 8 k)) x))))

(defun set-env (name value)
  (when (modus-windows-p)
    (w32 :bool "kernel32.dll!SetEnvironmentVariableW" name (or value 0))))

(defun start (exe command-line &key log)
  "Run COMMAND-LINE on this process's console and handles (its output in LOG, if given); wait,
   and return its exit code, or NIL if it did not start."
  (let ((si (octets 104)) (sa (octets 24)) (h nil))
    (put si 0 4 104)
    (when log
      (put sa 0 4 24) (put sa 16 4 1)                    ; SECURITY_ATTRIBUTES, inheritable
      (setf h (w32 :ptr "kernel32.dll!CreateFileW" (native log) #x40000000 3 (list :bytes sa) 2 128 0))
      (when (member h '(nil 0 -1 #xFFFFFFFFFFFFFFFF)) (return-from start nil))
      (put si 60 4 #x100) (put si 88 8 h) (put si 96 8 h)) ; STARTF_USESTDHANDLES
    (unwind-protect
         (multiple-value-bind (ok err pi)
             (w32 :bool "kernel32.dll!CreateProcessW" exe command-line 0 0 1 0 0 0
                  (list :bytes si) '(:buf 24))
           (declare (ignore err))
           (when ok
             (let ((process (modus "W32-OCTETS-GET" pi 0 :u64))
                   (thread (modus "W32-OCTETS-GET" pi 8 :u64)))
               (w32 :bool "kernel32.dll!CloseHandle" thread)
               (w32 :u32 "kernel32.dll!WaitForSingleObject" process #xFFFFFFFF)
               (multiple-value-bind (ok2 err2 code)
                   (w32 :bool "kernel32.dll!GetExitCodeProcess" process '(:out :u32))
                 (declare (ignore ok2 err2))
                 (w32 :bool "kernel32.dll!CloseHandle" process)
                 code))))
      (when h (w32 :bool "kernel32.dll!CloseHandle" h)))))

;;; --------------------------------------------------------------- the arguments

(defun command-line ()
  "The command line in Unicode: modus's argv is the ANSI one, where an accent is a `?'."
  (modus "W32-WSTR" (modus "W32-CALL" "kernel32.dll!GetCommandLineW")))

(defun split-command-line (s)
  "S as CommandLineToArgvW splits it: ((ARG START . END) ...), where in S each argument is."
  (let ((args '()) (i 0) (n (length s)))
    (loop
      (loop while (and (< i n) (member (char s i) '(#\Space #\Tab))) do (incf i))
      (when (>= i n) (return (nreverse args)))
      (let ((quoted nil) (arg (make-string-output-stream)) (start i))
        (loop while (and (< i n) (or quoted (not (member (char s i) '(#\Space #\Tab)))))
              do (let ((c (char s i)))
                   (cond ((char= c #\\)
                          (let ((k 0))
                            (loop while (and (< i n) (char= (char s i) #\\)) do (incf k) (incf i))
                            (cond ((and (< i n) (char= (char s i) #\"))
                                   (dotimes (j (floor k 2)) (write-char #\\ arg))
                                   (when (oddp k) (write-char #\" arg) (incf i)))
                                  (t (dotimes (j k) (write-char #\\ arg))))))
                         ((and quoted (char= c #\") (< (1+ i) n) (char= (char s (1+ i)) #\"))
                          (write-char #\" arg) (incf i 2))
                         ((char= c #\") (setf quoted (not quoted)) (incf i))
                         (t (write-char c arg) (incf i)))))
        (push (list* (get-output-stream-string arg) start i) args)))))

(defun own-arguments ()
  "((ARG START . END) ...) for kiln's own arguments: what follows `--script FILE', or `--kiln'."
  (let* ((argv (split-command-line (command-line)))
         (after (or (cddr (member "--script" argv :test #'string= :key #'car))
                    (cdr (member "--kiln" argv :test #'string= :key #'car)))))
    (loop while (and after (uiop:string-prefix-p "--workspace=" (car (first after)))) do (pop after))
    after))

(defun arguments ()
  (if (modus-windows-p)
      (mapcar #'car (own-arguments))
      ;; modus --script FILE ARG... keeps "--script FILE" in its argv; SBCL does not
      (let ((argv sb-ext:*posix-argv*))
        (if (equal (second argv) "--script") (cdddr argv) (rest argv)))))

(defun command-tail ()
  "The command line from kiln's command on, exactly as it was typed."
  (let ((own (own-arguments)))
    (if own (subseq (command-line) (second (first own))) "")))

(defun quoted (p)
  (format nil "\"~a\"" (substitute #\/ #\\ (namestring p))))

;;; ------------------------------------------------------------------ the program

(defun plain-name-p (name)
  (and (plusp (length name)) (char/= (char name 0) #\. #\-)
       (every (lambda (c) (or (alphanumericp c) (find c "-_."))) name)))

(defun first-line (file)
  (with-open-file (s file :element-type '(unsigned-byte 8))
    (let ((out (make-string-output-stream)))
      (loop for b = (read-byte s nil) until (or (null b) (= b 10)) do (write-char (code-char b) out))
      (get-output-stream-string out))))

(defun program-file (ws name)
  "The Lisp file `kiln run NAME' runs."
  (let* ((repo (under ws "~a/" name))
         (script (under repo "bin/~a" name))
         (lisp (under repo "bin/~a.lisp" name)))
    (cond ((not (probe-file repo)) (die "no ~a in ~a (kiln sync)" name (native ws)))
          ((probe-file script)
           (let ((line (first-line script)))
             (if (and (> (length line) 1) (string= (subseq line 0 2) "#!")
                      (or (search "sbcl" line) (search "modus" line)))
                 script
                 (die "~a is not a Lisp script (~a): it needs a Unix shell"
                      (native script) (string-right-trim '(#\Return) line)))))
          ((probe-file lisp) lisp)
          (t (die "~a has no bin/~a" name name)))))

(defun run-file (file name args)
  "FILE as sbcl --script would run it, with ARGS.  modus's reader has no #! line."
  (setf sb-ext:*posix-argv* (cons name args))
  (with-open-file (in file)
    (unless (uiop:string-prefix-p "#!" (first-line file)) (file-position in 0))
    (when (uiop:string-prefix-p "#!" (first-line file)) (read-line in nil))
    (let ((*package* (find-package "COMMON-LISP-USER"))
          (*load-pathname* file) (*load-truename* (truename file)))
      (loop for form = (read in nil in) until (eq form in) do (eval form))))
  (uiop:quit 0))

;;; --------------------------------------------------------------------- its core

(defun stamp (file)
  (ignore-errors
   (cons (with-open-file (s file :element-type '(unsigned-byte 8)) (file-length s))
         (file-write-date file))))

(defun fresh-p ()
  (loop for (file . was) in *core-sources* always (equal (stamp file) was)))

(defun loaded-files (text)
  "The files in what modus's LOAD-SYSTEM printed: one to a line, indented."
  (loop for line in (uiop:split-string text :separator '(#\Newline #\Return))
        for file = (string-trim " " line)
        when (and (uiop:string-prefix-p "    " line) (uiop:string-suffix-p file ".lisp") (probe-file file))
          collect file))

(defun source-files (text)
  "Every file the loaded systems came from.  modus's ASDF has no component objects to ask."
  (remove-duplicates
   (append (list *self*) (loaded-files text)
           (loop for name in (asdf:registered-systems)
                 for asd = (ignore-errors (asdf:system-source-file name))
                 when (and asd (probe-file asd)) collect (namestring asd)))
   :test #'string=))

(defun program-system (name)
  "NAME/cli if NAME.asd defines it, else NAME, else NIL."
  (and (ignore-errors (asdf:find-system name nil))
       (if (ignore-errors (asdf:find-system (concatenate 'string name "/cli") nil))
           (concatenate 'string name "/cli")
           name)))

(defun register-workspace (ws)
  (dolist (d (org-repos ws)) (pushnew d asdf:*central-registry* :test #'equal)))

(defun build-core (ws name core)
  "In a process of its own: load NAME's system and save CORE."
  (register-workspace ws)
  (let* ((system (program-system name))
         ;; modus's LOAD-SYSTEM names each file it loads only under *LOAD-VERBOSE*, which
         ;; --script does not promise: those lines are the list of the core's sources
         (text (with-output-to-string (*standard-output*)
                 (let ((*load-verbose* t))
                   (handler-bind ((warning #'muffle-warning)) (asdf:load-system system))))))
    (format t "~a~&" text)
    (unless (loaded-files text) (error "~a loaded no files" system))
    (setf *core-of* name
          *core-sources* (mapcar (lambda (f) (cons f (stamp f))) (source-files text)))
    (finish-output)
    (modus "SAVE-AND-DIE" (substitute #\/ #\\ (namestring core)))))

(defun core-file (ws name)
  "Where NAME's core is for this modus.exe, which is the only one that can read it."
  (let ((exe (substitute #\/ #\\ (self-exe))))
    (under ws ".kiln/run/~a/~a" name
           (or (env "KILN_RUN_CORE")
               (format nil "~d-~d.core" (car (stamp exe)) (cdr (stamp exe)))))))

;; before its first use: modus loads a file form by form, and warns of a call to a
;; function it has not seen yet
(defun failed-marker (core) (under core "~a.failed" (pathname-name core)))

(defun make-core (ws name core)
  "Save NAME's core; true if it is there afterwards."
  (ensure-directories-exist core)
  (let* ((log (under core "build.log"))
         (new (under core "new-~d.core" (w32 :u32 "kernel32.dll!GetCurrentProcessId")))
         (exe (self-exe)))
    (complain "saving a core for ~a (seconds, once)..." name)
    ;; Only this core is replaced (MoveFileExW below).  Its neighbours are other modus.exes'
    ;; -- kiln.cmd's vessel.exe and the release's modus-kiln-windows-x64.exe each have their
    ;; own -- and deleting them made two that took turns rebuild on every run.  A core is read
    ;; in and its file closed, so the one running can be replaced.
    (set-env "KILN_RUN_BUILD" (substitute #\/ #\\ (namestring new)))
    (set-env "KILN_ROOT" (native ws))
    (set-env "MODUS_LISP" nil)
    (start exe (format nil "~a --script ~a run ~a" (quoted exe) (quoted *self*) name) :log log)
    (set-env "KILN_RUN_BUILD" nil)
    (cond ((and (probe-file new)
                (w32 :bool "kernel32.dll!MoveFileExW" (native new) (native core) 1))
           t)
          (t (complain "no core for ~a: going on without one (~a)" name (native log))
             (with-open-file (s (failed-marker core) :direction :output :if-exists :supersede)
               (format s "~a~%" (native log)))
             nil))))

(defun failed-since-p (core)
  "True when saving CORE failed and none of the files the running core was made from has
   changed since: saving it again would fail again, so don't spend the seconds."
  (let ((m (probe-file (failed-marker core))))
    (and m *core-sources*
         (let ((when (file-write-date m)))
           (loop for (file) in *core-sources*
                 always (let ((st (stamp file))) (and st (<= (cdr st) when))))))))

(defun in-program (ws name thunk)
  "THUNK, run where NAME's systems are loaded: in NAME's core (on modus on Windows: saved, or this
   one), else after loading them here."
  (let ((build (env "KILN_RUN_BUILD")) (again (env "KILN_RUN_AGAIN")))
    (set-env "KILN_RUN_BUILD" nil)
    (set-env "KILN_RUN_AGAIN" nil)
    (cond (build (build-core ws name build))
          ((and (equal *core-of* name) (or again (fresh-p))) (funcall thunk))
          ((not (modus-windows-p)) (register-workspace ws) (funcall thunk))
          (t
           (register-workspace ws)
           (let ((core (core-file ws name)))
             (when (and (program-system name)
                        ;; a core that is there but is not the one running has not been looked at
                        (or (and (null *core-of*) (probe-file core))
                            (and (not (failed-since-p core)) (make-core ws name core))))
               (unless (null *core-of*) (set-env "KILN_RUN_AGAIN" "1"))
               (set-env "KILN_ROOT" (native ws))
               (set-env "MODUS_LISP" nil)
               (set-env "KILN_RUN_CORE" (file-namestring core))
               (let ((code (start (self-exe)
                                  (format nil "~a --core ~a --script ~a ~a" (quoted (self-exe)) (quoted core)
                                          (quoted *self*) (command-tail)))))
                 (when code (uiop:quit code))))
             ;; No new core.  In a stale one the program's systems are loaded at their old
             ;; versions: load them again, so what runs is what is on disk -- or the error
             ;; that kept the core from being saved is shown.
             (when (equal *core-of* name)
               (handler-bind ((warning #'muffle-warning))
                 (let ((*standard-output* (make-broadcast-stream)))
                   (asdf:load-system (program-system name))))))
           (funcall thunk)))))

(defun run (ws args)
  (let* ((name (or (first args) (die "run NAME [ARG ...]")))
         (file (if (plain-name-p name) (program-file ws name) (die "run: ~a is not a program's name" name))))
    (in-program ws name (lambda () (run-file file name (rest args))))))

;;; ------------------------------------------------------------------- patches

(defun cairn (&rest args)
  "cairn's command line on ARGS: (values EXIT-CODE OUTPUT ERRORS)."
  (let* ((err (make-string-output-stream))
         (code nil)
         (text (with-output-to-string (*standard-output*)
                 (let ((*error-output* err))
                   (setf code (funcall (find-symbol "MAIN" "CAIRN-CLI") args))))))
    (values code text (get-output-stream-string err))))

(defun text-lines (s) (remove "" (uiop:split-string s :separator '(#\Newline #\Return)) :test #'string=))

(defun patch-repo (repo dir)
  "REPO's patches in DIR/REPO-NAME/BRANCH/; a list of (BRANCH COUNT NOTE), and whether it has
   uncommitted changes."
  (let ((root (native repo)))
    ;; a checkout cloned before cairn kept remote-tracking refs cannot say what is pushed
    (unless (text-lines (nth-value 1 (cairn "-C" root "branch" "-r")))
      (complain "~a has no remote-tracking branches: fetching" (repo-name repo))
      (multiple-value-bind (code text errors) (cairn "-C" root "fetch")
        (declare (ignore text))
        (unless (eql code 0)
          (complain "~a: fetch failed, so no patches: ~a" (repo-name repo) (string-trim '(#\Newline) errors))
          (return-from patch-repo (values nil nil t))))))
  (let* ((root (native repo))
         (branches (mapcar (lambda (l) (string-trim "* " l))
                           (text-lines (nth-value 1 (cairn "-C" root "branch")))))
         (dirty (some (lambda (l) (not (uiop:string-prefix-p "??" l)))
                      (text-lines (nth-value 1 (cairn "-C" root "status" "-s")))))
         (made '()) (failed nil))
    (dolist (b branches)
      (unless (uiop:string-prefix-p "(" b)                ; (HEAD detached at ...)
        (let ((out (under dir "~a/~a/" (repo-name repo) b)))
          (dolist (old (directory (under out "*.patch"))) (delete-file old))
          (multiple-value-bind (code text errors)
              (cairn "-C" root "format-patch" "--unpushed" b "-o" (native out))
            (if (eql code 0)
                ;; cairn says on stderr what it left out as already upstream (a rebased branch),
                ;; and which commits it kept that look like upstream ones (amended)
                (let ((n (length (text-lines text)))
                      (note (format nil "~{~a~^; ~}" (text-lines errors))))
                  (when (or (plusp n) (plusp (length note)))
                    (push (list b n (and (plusp (length note)) note)) made)))
                (progn (setf failed t)
                       (complain "~a ~a: format-patch failed: ~a" (repo-name repo) b
                                 (string-trim '(#\Newline) errors))))))))
    (values (nreverse made) dirty failed)))

(defun patch (ws args)
  "Every local branch's unpushed commits, in every checkout of the org, as patches under DIR."
  (when (rest args) (die "patch [DIR]"))
  (let ((dir (dir-path (merge-pathnames (dir-path (or (first args) "patches")) (dir-path (uiop:getcwd)))))
        (any nil) (dirty '()) (failed '()))
    (unless (find-package "CAIRN-CLI")
      (handler-bind ((warning #'muffle-warning))
        (let ((*standard-output* (make-broadcast-stream))) (asdf:load-system "cairn/cli"))))
    ;; a worktree or a submodule keeps its .git as a file, which cairn cannot open yet
    (dolist (d (directory (under ws "*/")))
      (let ((git (under d ".git")))
        (when (and (probe-file git) (not (probe-file (under d ".git/HEAD"))))
          (complain "~a: its .git is a file (a git worktree or a submodule), which cairn cannot read: ~
                     no patches from it" (repo-name d)))))
    (dolist (repo (org-repos ws))
      (multiple-value-bind (made unclean broke) (patch-repo repo dir)
        (when unclean (push (repo-name repo) dirty))
        (when broke (push (repo-name repo) failed))
        (loop for (b n note) in made
              do (when (plusp n) (setf any t))
                 (format t "~a ~a: ~d patch~a~@[ (~a)~]~%" (repo-name repo) b n (if (= n 1) "" "es") note))))
    (if any
        (format t "~&in ~a; on a machine with git:  git -C REPO am ~a~aREPO~aBRANCH~a*.patch~%"
                (native dir) (native dir) #1=(if (windows-p) #\\ #\/) #1# #1#)
        (format t "~&no commits that a remote does not have~%"))
    (when dirty
      (format t "uncommitted changes, which are in no patch: ~{~a~^, ~}~%" (reverse dirty)))
    (finish-output)
    ;; a script must be able to tell that some patches are missing
    (when failed (complain "no patches from ~{~a~^, ~}: see above" (reverse failed)))
    (uiop:quit (if failed 1 0))))

(defun main (&optional (args (arguments)) (ws (default-workspace)))
  (cond ((equal (first args) "run") (run ws (rest args)))
        ((equal (first args) "path") (path ws (rest args)) (uiop:quit 0))
        ((equal (first args) "patch")
         (in-program ws "cairn" (lambda () (patch ws (rest args)))))
        (t (die "run.lisp: run NAME [ARG ...], path [--bin], or patch [DIR]"))))

;; loaded by boot/kiln.lisp, this only defines
(unless (find-package "KILN") (main))
