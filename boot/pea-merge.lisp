;;;; pea-merge.lisp -- kiln peas: one pea per library with every writer's compiled layer.  Each
;;;; writer (boot/pea-write.lisp, a hosted modus CLI of one kind: i386, x64, aarch64 ...) left
;;;; its peas, NAME.pea, in a directory of its own; here they become one: the source layer, which
;;;; is the same in all (the same :SOURCE-ID, else this stops), and each writer's layer, which
;;;; its class names (its :ROOT, PEA-IMAGE-CLASS's tag) -- an image replays the one its class
;;;; and compiler accept and reads the source where none does.  Bound before this file is loaded:
;;;;   *NAMES*  the peas, dependencies first (the plan's order)
;;;;   *DIRS*   the writers' directories, each ending in /
;;;;   *OUT*    the directory to write NAME.pea to, and the pod
;;;;   *POD*    the pod's name (its file *OUT*NAME.pod), or NIL for none
;;;;   *ROOTS*  the pod's roots (pea names), or NIL for the last
;;;;   *ALIASES* ((ASKED-FOR SYSTEM) ...), for the set
;;;; Where lib/pea-net.lisp is loaded too, their set goes in *OUT*peas.set: what PEA-GET installs
;;;; from, by its SHA-256.
;; Only reads what the writers wrote; no layer is used here, so trust does not come into it.
(defun kpm-layer (pea plist)
  "LAYER of PEA as PEA-BUILD's :LAYERS takes it: (PLIST . ((PATH . OCTETS) ...)).  Every entry below
   its root, not PEA-LAYER-FILES: that names the library's files, and leaves out what the layer
   keeps beside them (.packed/, its functions), without which nothing in it loads."
  (let ((root (getf plist :root)) (files nil))
    (dolist (e (pea-places pea) (cons plist (nreverse files)))
      (when (%pea-prefix-p root (car e))
        (push (cons (subseq (car e) (length root)) (pea-entry pea (car e))) files)))))

(let ((merged nil))
  (dolist (name *names*)
    (let ((peas (remove nil (mapcar (lambda (d) (let ((f (concatenate 'string d name ".pea")))
                                                  (and (probe-file f) (pea-from-octets (%pea-read-file f)))))
                                    *dirs*)))
          (layers nil) (roots nil))
      (unless peas (error "pea-merge: no writer made ~a" name))
      (let ((first (car peas)))
        (dolist (p peas)
          (unless (equal (pea-source-id p) (pea-source-id first))
            (error "pea-merge: ~a's writers had different sources (~a, ~a)" name (pea-source-id first) (pea-source-id p))))
        (dolist (p peas)
          (dolist (l (pea-layers p))
            ;; one layer a class: two writers of one class made the same thing
            (unless (or (eq (getf l :kind) :source) (member (getf l :root) roots :test #'equal))
              (push (getf l :root) roots)
              (push (kpm-layer p l) layers))))
        (let* ((m (pea-manifest first))
               (octets (pea-build :name name :systems (getf m :systems) :default (getf m :default)
                                  :depends-on (getf m :depends-on)
                                  :layers (cons (kpm-layer first (pea-source-layer first)) (nreverse layers)))))
          (%pea-write-file (concatenate 'string *out* name ".pea") octets)
          (push octets merged)
          (format t "~&MERGED ~a ~d bytes, ~d layer~:p:~{ ~a~}~%" name (length octets) (length roots)
                  (mapcar (lambda (r) (string-right-trim "/" r)) (reverse roots)))))))
  (when (fboundp 'pea-set-build)
    (let ((set (funcall 'pea-set-build (reverse merged) :aliases *aliases*)))
      (%pea-write-file (concatenate 'string *out* "peas.set") set)
      (format t "~&SET ~a ~d peas~%" (%pea-hex (pea-sha256 set)) (length merged))))
  (when *pod*
    (let* ((file (concatenate 'string *out* *pod* ".pod"))
           (pod (pod-build :name *pod* :roots *roots* :members (reverse merged))))
      (%pea-write-file file pod)
      (format t "~&POD ~a ~d bytes, ~d peas~%" file (length pod) (length merged)))))
