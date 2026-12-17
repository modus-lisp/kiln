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
;;;;   *OUT*    (optional) a directory to copy each pea to as NAME.pea
;;;; A cached pea is reused when it has this member's source and the same systems of it (two
;;;; builds can want different ones: cl-transport with its event loop and without), depends on
;;;; the same peas, and its layer was built against what is installed here now (the members before it, at their sources, and this compiler).
;;;; It is only registered: loaded (replayed) only once a member after it must be made, which
;;;; loads every member before it first.  A member made is loaded from source with its records
;;;; captured, and its new pea is cached.
;; The peas here are this build's own (its cache, written by it): their layers are used unsigned.
;; The image they go to is told the pod's SHA-256 instead (POD-INSTALL-IN-MEMORY :SHA256).
(setq *pea-trust* :any)
(defvar *t0* (get-internal-real-time))
(defun kpw-ms (t0) (round (* 1000 (- (get-internal-real-time) t0)) internal-time-units-per-second))
(let ((peas nil) (made 0) (kept 0) (unloaded nil))
  (dolist (m *plan*)
    (destructuring-bind (name dir deps systems files) m
      (let* ((t0 (get-internal-real-time))
             (sys (mapcar (lambda (s) (list :name s :asd (concatenate 'string (subseq s 0 (or (position #\/ s) (length s))) ".asd")))
                          systems))
             (source (cons (list :kind :source)
                           (mapcar (lambda (f) (cons f (%pea-read-file (concatenate 'string dir f)))) files)))
             (sid (pea-source-id (pea-from-octets (pea-build :name name :depends-on deps :systems sys :layers (list source)))))
             (file (concatenate 'string *cache* name "@" sid ".pea"))
             (cached (and (probe-file file) (ignore-errors (pea-read file))))
             (reuse (and cached
                         (equal (mapcar (lambda (s) (getf s :name)) (getf (pea-manifest cached) :systems)) systems)
                         (equal (pea-depends-on cached) deps)
                         (pea-usable-layers cached)
                         t)))
        (if reuse
            (progn (pea-register cached) (push (list cached systems) unloaded) (incf kept))
            (let* ((layer (progn
                            (dolist (u (reverse unloaded)) (pea-load (first u) :systems (second u)))
                            (setq unloaded nil)
                            (pea-mvm-layer dir systems :depends-on deps)))
                   (octets (pea-build :name name :depends-on deps :systems sys :layers (list source layer))))
              (ensure-directories-exist file)
              (%pea-write-file file octets)
              (pea-register (pea-from-octets octets))
              (incf made)))
        (push (%pea-read-file file) peas)
        (when (and (boundp '*out*) (symbol-value '*out*))
          (%pea-write-file (concatenate 'string (symbol-value '*out*) name ".pea") (car peas)))
        (format t "~&PEA ~a ~a ~d ms~%" name (if reuse "cached" "made") (kpw-ms t0)))))
  (if *pod*
      (let ((pod (pod-build :name "t420-desk" :roots '("t420-desk") :members (nreverse peas))))
        (%pea-write-file *pod* pod)
        (format t "~&POD ~a ~d bytes: ~d made, ~d cached, ~d ms~%" *pod* (length pod) made kept (kpw-ms *t0*)))
      (format t "~&PEAS ~d made, ~d cached, ~d ms~%" made kept (kpw-ms *t0*))))
