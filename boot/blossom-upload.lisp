;;;; blossom-upload.lisp -- kiln peas --blossom: put peas on a Blossom server.
;;;;
;;;;   sbcl --script blossom-upload.lisp ROOT SERVER KEYFILE FILE...
;;;;
;;;; ROOT is the workspace (cl-nostr from it); SERVER the server's base URL; KEYFILE a file holding
;;;; the uploader's secret key, 64 hex digits -- the key desks trust in their :blossom :pubkeys.
;;;; Each FILE goes up as application/x-modus-pea (a .set as application/x-modus-pea-set); prints "UP <sha256> <file>" for each, and
;;;; exits 1 if any did not.

(require :asdf)
(let ((ql (merge-pathnames "quicklisp/setup.lisp" (user-homedir-pathname))))
  (when (probe-file ql) (load ql)))
(destructuring-bind (root server keyfile &rest files) (rest sb-ext:*posix-argv*)
  (asdf:initialize-source-registry
   `(:source-registry (:exclude "vendor" "deps" ".claude" ".git" "test-data")
                      (:tree ,(uiop:ensure-directory-pathname root)) :inherit-configuration))
  (handler-bind ((warning #'muffle-warning)) (asdf:load-system "cl-nostr"))
  (let ((kp (funcall (find-symbol "KEYPAIR-FROM-SECRET" "CL-NOSTR.KEYS")
                     (string-trim '(#\Space #\Newline #\Return #\Tab) (uiop:read-file-string keyfile))))
        (bad 0))
    (format t "uploader ~a~%" (funcall (find-symbol "PUBLIC-HEX" "CL-NOSTR.KEYS") kp))
    (dolist (f files)
      (handler-case
          (let ((data (with-open-file (s f :element-type '(unsigned-byte 8))
                        (let ((v (make-array (file-length s) :element-type '(unsigned-byte 8))))
                          (read-sequence v s) v))))
            (format t "UP ~a ~a~%"
                    (funcall (find-symbol "BLOSSOM-UPLOAD" "CL-NOSTR.BLOSSOM") server data kp
                             :content-type (if (equal (pathname-type f) "set")
                                               "application/x-modus-pea-set"
                                               "application/x-modus-pea"))
                    (file-namestring f)))
        (error (e) (incf bad) (format t "FAILED ~a: ~a~%" (file-namestring f) e)))
      (finish-output))
    (uiop:quit (if (zerop bad) 0 1))))
