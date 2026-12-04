;;;; sign.lisp -- sign an app bundle (or a lone executable) with no Apple tool: vessel's host/build/macho-sign.lisp writes the
;;;; signature, vessel's darwin-sign.lisp has the keychain's identity sign it (the key never leaves the keychain).
;;;; kiln mac build runs it on kiln's signer (a modus CLI, kept signed by the same identity, so the
;;;; keychain's Always Allow holds from one build to the next):
;;;;
;;;;   SIGN_PATH=Modus.app SIGN_ID=org.modus-lisp.modus [SIGN_IDENTITY="Apple Development"] [SIGN_EXE=1]
;;;;     [SIGN_PROFILE=x.mobileprovision] [SIGN_IPA=out.ipa]   modus-sign --script kiln/boot/sign.lisp
;;;;
;;;; A device's app (SIGN_PROFILE): the profile is embedded (embedded.mobileprovision) and its entitlements are the
;;;; signature's; SIGN_IPA then packages it for an install over the air (Payload/NAME.app, cram's zip).
;;;; SIGN_PROFILE=auto finds the profile for SIGN_ID in Xcode's folders, for SIGN_PLATFORM (iOS, the default, or tvOS).
;;;;
;;;; With no such identity in the keychain the app is signed ad hoc (it runs here; the system asks again for a
;;;; permission after each build).  KILN_ROOT, KILN_MODUS and KILN_VESSEL as kiln sets them.

(defun %env (name &optional default)
  (let ((v (modus-int::%cli-getenv name))) (if (and v (plusp (length v))) v default)))

(defvar *kiln-root* (or (%env "KILN_ROOT") (error "sign: KILN_ROOT is not set")))
(dolist (repo (quote ("seal" "natrium" "cl-transport" "cram")))
  (push (concatenate 'string *kiln-root* "/" repo "/") asdf:*central-registry*))
(let ((ql (%env "KILN_QL")))
  (when ql (dolist (d (directory (concatenate 'string ql "/*/"))) (push d asdf:*central-registry*))))
(asdf:load-system "natrium")
(asdf:load-system "seal")
(asdf:load-system "cram")                         ; the .ipa's zip (read before it is asked for)

(load (concatenate 'string (%env "KILN_VESSEL" (concatenate 'string *kiln-root* "/vessel/src")) "/darwin-c.lisp"))
;; the signer's Mach-O half: vessel's host/build/macho-sign.lisp (KILN_VESSEL is vessel's src/)
(load (concatenate 'string (%env "KILN_VESSEL" (concatenate 'string *kiln-root* "/vessel/src")) "/../host/build/macho-sign.lisp"))
(load (concatenate 'string (%env "KILN_VESSEL" (concatenate 'string *kiln-root* "/vessel/src")) "/darwin-sign.lisp"))

(defun %copy (from to)
  (with-open-file (in from :element-type '(unsigned-byte 8))
    (with-open-file (out to :direction :output :element-type '(unsigned-byte 8) :if-exists :supersede)
      (let ((buf (make-array (* 1024 1024) :element-type '(unsigned-byte 8))))
        (loop for n = (read-sequence buf in) while (plusp n) do (write-sequence buf out :end n))))))

(defun %ipa (app ipa)
  "APP (a device's, signed) as an .ipa at IPA: Payload/NAME.app/..., deflated (cram, ~15 MB/s on modus: the world
   and the executable go to an eighth and a fifth), the executable's mode kept."
  (let* ((app (string-right-trim "/" app))
         (leaf (subseq app (1+ (position #\/ app :from-end t))))
         (root (concatenate 'string app "/"))
         (tmp (concatenate 'string ipa ".new")))
    (with-open-file (s tmp :direction :output :element-type '(unsigned-byte 8) :if-exists :supersede)
      (let ((zw (cram:make-zip-writer s)))
        (cram:zip-add-directory zw "Payload/")
        (cram:zip-add-directory zw (format nil "Payload/~a/" leaf))
        (dolist (f (sort (mapcar #'namestring (directory (concatenate 'string root "**/*.*"))) #'string<))
          (let ((rel (subseq f (length root))))
            (if (char= (char f (1- (length f))) #\/)
                (cram:zip-add-directory zw (format nil "Payload/~a/~a" leaf rel))
                (cram:zip-add-file zw (format nil "Payload/~a/~a" leaf rel) f
                                   :mode (if (string= rel "modus") #o755 #o644)))))
        (cram:zip-finish zw)))
    (rename-file tmp ipa)
    (format t "~&sign: packaged ~a~%" ipa)))

(defun %iso-now ()
  (multiple-value-bind (s mi h d mo y) (decode-universal-time (get-universal-time) 0)
    (format nil "~4,'0d-~2,'0d-~2,'0dT~2,'0d:~2,'0d:~2,'0dZ" y mo d h mi s)))

(defun %find-profile (bundle-id platform)
  "The provisioning profile for BUNDLE-ID on PLATFORM (\"iOS\", \"tvOS\") that expires last and has not yet, from
   Xcode's folders: its path, or an error that says what to do."
  (let ((now (%iso-now)) (best nil) (best-exp ""))
    (dolist (dir '("Library/Developer/Xcode/UserData/Provisioning Profiles/" "Library/MobileDevice/Provisioning Profiles/"))
      (dolist (p (ignore-errors (directory (merge-pathnames (concatenate 'string dir "*.mobileprovision")
                                                            (user-homedir-pathname)))))
        (let* ((pl (ignore-errors (modus.macho-sign:profile p)))
               (id (and pl (modus.macho-sign:profile-get (modus.macho-sign:profile-get pl "Entitlements")
                                                         "application-identifier")))
               (exp (and pl (second (modus.macho-sign:profile-get pl "ExpirationDate")))))
          (when (and id exp (> (length id) 11) (string= (subseq id 11) bundle-id)
                     (member platform (rest (modus.macho-sign:profile-get pl "Platform")) :test #'string=)
                     (string< now exp) (string< best-exp exp))
            (setf best (namestring p) best-exp exp)))))
    (or best (error "no ~a provisioning profile for ~a: build any ~a app with that bundle id in Xcode once, or pass ~
                     --profile" platform bundle-id platform))))

(let ((path (or (%env "SIGN_PATH") (error "sign: SIGN_PATH is not set")))
      (id (or (%env "SIGN_ID") (error "sign: SIGN_ID is not set")))
      (identity (%env "SIGN_IDENTITY" "Apple Development"))
      (exe (%env "SIGN_EXE"))
      (profile (let ((p (%env "SIGN_PROFILE"))) (if (equal p "auto") (%find-profile (%env "SIGN_ID") (%env "SIGN_PLATFORM" "iOS")) p))))
  (handler-case
      (progn
        (if (kiln-sign:signing-identity identity)
            (cond (exe (kiln-sign:sign-exe path :identifier id :identity identity))
                  (profile
                   (let* ((pl (modus.macho-sign:profile profile))
                          (ents (modus.macho-sign:profile-get pl "Entitlements")))
                     (%copy profile (concatenate 'string (string-right-trim "/" path) "/embedded.mobileprovision"))
                     (kiln-sign:sign-app path :identifier id :identity identity
                                              :entitlements (modus.macho-sign:plist-xml ents)
                                              :entitlements-der (modus.macho-sign:entitlements-der-blob ents)
                                              ;; one of the certificates the profile lets sign: never an expired one
                                              :certificates (mapcar #'second
                                                                    (rest (modus.macho-sign:profile-get
                                                                           pl "DeveloperCertificates"))))))
                  (t (kiln-sign:sign-app path :identifier id :identity identity)))
            (progn
              (format t "~&sign: no ~a identity in the keychain: signing ~a ad hoc~%" identity path)
              (if exe
                  (modus.macho-sign:sign-file path :identifier id)
                  (modus.macho-sign:sign-bundle path :identifier id))))
        (when (%env "SIGN_IPA") (%ipa path (%env "SIGN_IPA")))
        (finish-output)
        (uiop:quit 0))
    (serious-condition (e)
      (format t "~&sign: ~a~%" e) (finish-output)
      (uiop:quit 1))))
