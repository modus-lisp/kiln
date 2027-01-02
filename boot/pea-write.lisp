;;;; pea-write.lisp -- make (or reuse) a pea for each library of a plan, with this image's
;;;; compiled layer, and write the pod: kiln t420 --peas (the desk's pod) and kiln peas (one
;;;; writer per kind of image, merged after by boot/pea-merge.lisp).  Run in a hosted modus CLI
;;;; built from the image's own modus: its compiler is the "modus" each layer is built against
;;;; (an image declines another's layers and reads their source -- slower, never wrong).  Bound
;;;; before this file is loaded:
;;;;   *PLAN*   ((NAME DIR (DEP ...) (SYSTEM ...) (FILE ...)) ...), dependencies first
;;;;            (boot/pea-plan.py)
;;;;   *CACHE*  a directory of peas kept between builds, NAME@SOURCE-ID.pea
;;;;   *POD*    the pod to write, or NIL for none
;;;;   *OUT*    (optional) a directory to copy each pea to as NAME.pea; with lib/pea-net.lisp loaded,
;;;;            also peas.set, which names them all
;;;;   *SINCE*  (optional) the file *STRUCTS* wrote for the last release: its structures' slots keep
;;;;            their places in these peas, so a desk running that release can take them live (modus
;;;;            lib/pea.lisp, THE ORDER OF SLOTS)
;;;;   *STRUCTS* (optional) a file to write this release's structures to: ((PEA (PACKAGE NAME SLOT ...) ...) ...)
;;;; A cached pea is reused when it has this member's source and the same systems of it (two
;;;; builds can want different ones: cl-transport with its event loop and without), depends on
;;;; the same peas, and its layer was built against what is installed here now (the members before it, at their sources, and this compiler).
;;;; It is only registered: loaded (replayed) only once a member after it must be made, which
;;;; loads every member before it first.  A member made is loaded from source with its records
;;;; captured, and its new pea is cached.
;; The peas here are this build's own (its cache, written by it): their layers are used unsigned.
;; The image they go to is told the pod's SHA-256 instead (POD-INSTALL-IN-MEMORY :SHA256).
(setq *pea-trust* :any)
(when (fboundp 'pea-note-runtime) (funcall 'pea-note-runtime))      ; before any library is loaded here
(defvar *t0* (get-internal-real-time))
(defun kpw-ms (t0) (round (* 1000 (- (get-internal-real-time) t0)) internal-time-units-per-second))
(defvar *kpw-since* (and (boundp '*since*) (symbol-value '*since*)
                         (with-open-file (s (symbol-value '*since*)) (let ((*read-eval* nil)) (read s)))))
(defun kpw-structs (pea) (getf (find :source (pea-layers pea) :key (lambda (l) (getf l :kind)) :test-not #'eq) :structs :none))
;; A repository of two peas (NAME, NAME+2), the first from the cache: loading that one defined all the
;; repository's systems, with their files where the cached pea is unpacked, and what is loaded from
;; there is not the library at DIR, so none of it was recorded.  Forget those, so that they are found at DIR.
(defun kpw-own-definitions (systems) (mapc #'asdf:clear-system systems))
;; WHO MADE A CACHED PEA is beside it, in PEA.by: (WRITER FUNCTIONS-KEPT-AS-SOURCE).  One that kept some
;; is made again by another writer: most such functions are a compiler's fault, and with it mended they
;; stayed as they were, for the pea's own source had not changed (an image with no compiler stopped at one).
(defvar *kpw-writer* (let ((argv (find-symbol "*POSIX-ARGV*" "SB-EXT"))) (or (and argv (boundp argv) (car (symbol-value argv))) "")))
(defun kpw-by (file) (ignore-errors (with-open-file (s (concatenate 'string file ".by")) (let ((*read-eval* nil)) (read s)))))
(defun kpw-note-by (file kept)
  (with-open-file (o (concatenate 'string file ".by") :direction :output :if-exists :supersede)
    (format o "~s~%" (list *kpw-writer* kept))))
(defun kpw-holds-p (by) (and (consp by) (consp (cdr by)) (or (eql (second by) 0) (equal (first by) *kpw-writer*))))
(defun kpw-kept-in (said)
  "How many functions the writer says it kept as source (PEA-MVM-LAYER)."
  (let ((e (search " kept as source, compiled at each load" said)))
    (if e (let ((b (search "pea: " said :end2 e :from-end t))) (parse-integer said :start (+ b 5) :junk-allowed t)) 0)))
(let ((peas nil) (made 0) (kept 0) (unloaded nil) (structs nil))
  (dolist (m *plan*)
    (destructuring-bind (name dir deps systems files) m
      (let* ((t0 (get-internal-real-time))
             (sys (mapcar (lambda (s) (list :name s :asd (concatenate 'string (subseq s 0 (or (position #\/ s) (length s))) ".asd")))
                          systems))
             (source (cons (list :kind :source)
                           (mapcar (lambda (f) (cons f (%pea-read-file (concatenate 'string dir f)))) files)))
             (sid (pea-source-id (pea-from-octets (pea-build :name name :depends-on deps :systems sys :layers (list source)))))
             (since (cdr (assoc name *kpw-since* :test #'string=)))
             (file (concatenate 'string *cache* name "@" sid
                                (if since (concatenate 'string "+" (subseq (%pea-hex (pea-sha256 (%pea-octets-of-string (prin1-to-string since)))) 0 8)) "")
                                ".pea"))
             (cached (and (probe-file file) (kpw-holds-p (kpw-by file)) (ignore-errors (pea-read file))))
             (said (make-string-output-stream))
             (reuse (and cached
                         (equal (mapcar (lambda (s) (getf s :name)) (getf (pea-manifest cached) :systems)) systems)
                         (equal (pea-depends-on cached) deps)
                         (pea-usable-layers cached)
                         (listp (kpw-structs cached))      ; from before layers said it
                         t)))
        (if reuse
            (progn (pea-register cached) (push (list cached systems) unloaded) (incf kept))
            (multiple-value-bind (layer order)
                (progn
                  (dolist (u (reverse unloaded)) (pea-load (first u) :systems (second u)))
                  (setq unloaded nil)
                  (kpw-own-definitions systems)
                  (let ((*standard-output* (make-broadcast-stream *standard-output* said)))
                    (pea-mvm-layer dir systems :name name :depends-on deps :structs since)))
             ;; a layer of nothing replays nothing: every desk would read the source, and only be slower
             (unless (cdr layer) (error (format nil "~a: nothing of it was recorded" name)))
             (let ((octets (pea-build :name name :depends-on deps :systems sys
                                      :layers (list (if order (append source (list (cons +pea-struct-order+ order))) source)
                                                    layer))))
              (when order (format t "~&ORDER ~a: ~a~%" name (map 'string #'code-char order)))
              (ensure-directories-exist file)
              (%pea-write-file file octets)
              (kpw-note-by file (kpw-kept-in (get-output-stream-string said)))
              (pea-register (pea-from-octets octets))
              (incf made))))
        (push (cons name (kpw-structs (pea-from-octets (%pea-read-file file)))) structs)
        (push (%pea-read-file file) peas)
        (when (and (boundp '*out*) (symbol-value '*out*))
          (%pea-write-file (concatenate 'string (symbol-value '*out*) name ".pea") (car peas)))
        (format t "~&PEA ~a ~a ~d ms~%" name (if reuse "cached" "made") (kpw-ms t0)))))
  (when (and (boundp '*structs*) (symbol-value '*structs*))
    (with-open-file (o (symbol-value '*structs*) :direction :output :if-exists :supersede)
      (let ((*package* (find-package "KEYWORD"))) (format o "~s~%" (reverse structs)))))
  (when (and (boundp '*out*) (symbol-value '*out*) (fboundp 'pea-set-build))
    (let ((set (funcall 'pea-set-build (reverse peas))))
      (%pea-write-file (concatenate 'string (symbol-value '*out*) "peas.set") set)
      (format t "~&SET ~a ~d peas~%" (%pea-hex (pea-sha256 set)) (length peas))))
  (if *pod*
      (let ((pod (pod-build :name "t420-desk" :roots '("t420-desk") :members (nreverse peas))))
        (%pea-write-file *pod* pod)
        (format t "~&POD ~a ~d bytes: ~d made, ~d cached, ~d ms~%" *pod* (length pod) made kept (kpw-ms *t0*)))
      (format t "~&PEAS ~d made, ~d cached, ~d ms~%" made kept (kpw-ms *t0*))))
