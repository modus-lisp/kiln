;;;; release.lisp -- a desk's update (kiln t420 --update=DIR) released: its peas put on Blossom servers, and
;;;; one signed event that names their peas.set.  What the event is, and whose are taken: cl-nostr/release;
;;;; what a desk does with it: vessel src/pc-live.lisp.  LISP_WORKSPACE names the workspace (cl-nostr).
;;;;
;;;;   sbcl --script release.lisp --new-key KEYFILE
;;;;     a key for releases alone: its secret in KEYFILE (mode 600, never overwritten), its public key said.
;;;;   sbcl --script release.lisp --peas DIR --channel NAME --build N --key-file KEYFILE --server URL ... --relay URL ...
;;;;                              [--text LINE] [--event OUT.json] [--publish]
;;;;     the release: the peas, and the system beside them if DIR has one.  N is greater than the last one's, and than
;;;;     the --build of the images it is for.
;;;;   sbcl --script release.lisp --releasers KEY[,KEY...] --key-file OWNER-KEYFILE --relay URL ... [--publish]
;;;;     an owner's list: the keys (npub or hex) whose releases that owner's machines take, all of them;
;;;;     it replaces the owner's last list, so a key left out of it is struck out.
;;;;
;;;; Only shown, unless --publish.  Then every pea a server has not is put there, all are fetched back and
;;;; hashed, and the event goes to the relays, last.  No server or relay is assumed.
;;;; --server DESK-URL=URL: the server is DESK-URL to a desk and URL from here.

(require :asdf) (require :sb-posix)
(asdf:initialize-source-registry
 `(:source-registry (:exclude "vendor" "deps" ".claude" ".git" "test-data")
                    (:tree ,(uiop:ensure-directory-pathname (or (sb-ext:posix-getenv "LISP_WORKSPACE") (error "set LISP_WORKSPACE"))))
                    :inherit-configuration))
(let ((ql (merge-pathnames "quicklisp/setup.lisp" (user-homedir-pathname)))) (when (probe-file ql) (load ql)))
(handler-bind ((warning #'muffle-warning))
  (let ((*standard-output* (make-broadcast-stream))) (asdf:load-system "cl-nostr")))

(defvar *args* (rest sb-ext:*posix-argv*))
(defun args (name) (loop for (a b) on *args* when (string= a name) collect b))
(defun opt (name &optional default) (or (first (args name)) default))
(defun need (name) (or (opt name) (progn (format t "release: ~A is missing~%" name) (uiop:quit 2))))
(defun publish-p () (member "--publish" *args* :test #'string=))
(defun octets (file)
  (with-open-file (s file :element-type '(unsigned-byte 8))
    (let ((v (make-array (file-length s) :element-type '(unsigned-byte 8)))) (read-sequence v s) v)))
(defun sha (octets) (cl-nostr.util:bytes->hex (natrium:sha256 octets)))
(defun keypair ()
  (cl-nostr.keys:keypair-from-secret (string-trim '(#\Space #\Newline #\Return #\Tab) (uiop:read-file-string (need "--key-file")))))

(defun send (event relays)
  "EVENT to RELAYS; true if one took it."
  (let ((good 0))
    (dolist (u relays (plusp good))
      (handler-case
          (let ((r (cl-nostr.relay:connect-relay u)) (answer nil))
            (cl-nostr.relay:publish r event :on-ok (lambda (ok why) (setq answer (list ok why))))
            (loop repeat 100 until answer do (cl-nostr.relay:pump 0.1))
            (when (first answer) (incf good))
            (format t "~:[NO~;OK~] ~A ~@[~A~]~%" (first answer) u (second answer)))
        (error (e) (format t "NO ~A ~A~%" u e))))))

(defun fetched (server sha)
  "What SERVER gives for SHA, or NIL."
  (ignore-errors (cl-nostr.blossom::fetch-bytes
                  (cl-nostr.blossom:blossom-fetch (cl-nostr.blossom:blossom-url server sha) :expect sha))))

(defun finish (event relays)
  "Show EVENT; publish it if told to."
  (let ((json (cl-nostr.event:event->json event)))
    (format t "~A~%" json)
    (when (opt "--event") (with-open-file (o (opt "--event") :direction :output :if-exists :supersede) (write-string json o)))
    (cond ((publish-p) (uiop:quit (if (send event relays) 0 1)))
          (t (format t "Nothing was sent (--publish does it): to ~{~A~^ ~}~%" relays)))))

(cond
  ((opt "--new-key")
   (let* ((kp (cl-nostr.keys:generate-keypair))
          (fd (sb-posix:open (opt "--new-key") (logior sb-posix:o-wronly sb-posix:o-creat sb-posix:o-excl) #o600)))
     (with-open-stream (o (sb-sys:make-fd-stream fd :output t)) (write-line (cl-nostr.keys:secret-hex kp) o))
     (format t "release key ~A~%~A~%its secret in ~A~%" (cl-nostr.keys:public-hex kp)
             (cl-nostr.bech32:npub-encode (cl-nostr.keys:public-hex kp)) (opt "--new-key"))))
  ((opt "--releasers")
   (let ((keys (mapcar #'cl-nostr.bech32:pubkey-hex (remove "" (uiop:split-string (opt "--releasers") :separator ",") :test #'string=))))
     (need "--relay")
     (format t "releasers: ~{~A~^ ~}~%" (mapcar #'cl-nostr.bech32:npub-encode keys))
     (finish (cl-nostr.event:build-event (keypair) 30000 "" :tags (cl-nostr.release:releasers-tags keys)) (args "--relay"))))
  (t
   (let* ((dir (uiop:ensure-directory-pathname (need "--peas"))) (kp (keypair)) (channel (need "--channel"))
          (build (parse-integer (need "--build"))) (set (octets (merge-pathnames "peas.set" dir)))
          (servers (progn (need "--server")
                          (mapcar (lambda (s) (let ((e (position #\= s))) (cons (subseq s 0 e) (string-right-trim "/" (if e (subseq s (1+ e)) s)))))
                                  (args "--server"))))
          (entries (getf (let ((*package* (find-package "KEYWORD")) (*read-eval* nil))
                           (read-from-string (sb-ext:octets-to-string set :external-format :utf-8)))
                         :peas))
          (blobs (cons (list (sha set) set "application/x-modus-pea-set" "peas.set")
                       (mapcar (lambda (e)
                                 (let ((v (octets (merge-pathnames (concatenate 'string (getf e :name) ".pea") dir))))
                                   (assert (string= (sha v) (getf e :sha256)) () "~A.pea is not the one peas.set names" (getf e :name))
                                   (list (getf e :sha256) v "application/x-modus-pea" (getf e :name))))
                               entries)))
          ;; the image's own files, in pieces, where the update brings them (kiln t420 --update --sd-image)
          (system (getf (let ((*package* (find-package "KEYWORD")) (*read-eval* nil))
                          (read-from-string (sb-ext:octets-to-string set :external-format :utf-8)))
                        :system))
          (blobs (append blobs
                         (loop for (nil . f) in (getf system :files)
                               append (loop for (h) in (getf f :pieces)
                                            for v = (octets (merge-pathnames (concatenate 'string "system/" h ".z") dir))
                                            do (assert (string= (sha v) h) () "system/~A.z is not what its name says" h)
                                            collect (list h v "application/zlib" (concatenate 'string "system/" h))))))
          (event (cl-nostr.event:build-event kp cl-nostr.release::+kind-release+ (opt "--text" "")
                                             :tags (cl-nostr.release:release-tags channel build (sha set) (length set) (mapcar #'car servers)))))
     (need "--relay")
     ;; a desk that ran it would think itself another build than the one it took
     (when system (assert (eql build (getf system :build)) () "its system was made as build ~A (kiln t420 --build), not ~A" (getf system :build) build))
     (format t "build ~D of ~A: ~D peas~:[~;, a system~], ~D bytes, by ~A~%" build channel (length entries) system
             (reduce #'+ blobs :key (lambda (b) (length (second b)))) (cl-nostr.keys:public-hex kp))
     (when (publish-p)
       (dolist (s (mapcar #'cdr servers))
         (let ((put 0))
           (dolist (b blobs)
             (destructuring-bind (sha v type name) b
               (unless (equalp v (fetched s sha))
                 (cl-nostr.blossom:blossom-upload s v kp :content-type type)
                 (incf put)
                 (assert (equalp v (fetched s sha)) () "~A gives back something else for ~A" s name))))
           (format t "UP ~A: ~D new of ~D~%" s put (length blobs)))))
     (finish event (args "--relay")))))
