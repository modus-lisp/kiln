;;;; mac-desk.lisp — the desk in a native macOS window, LOADED FROM SOURCE at startup.
;;;;
;;;;   KILN_ROOT=… KILN_QL=… modus-gui-app < commands
;;;;   (load "/…/kiln/boot/mac-desk.lisp")
;;;;
;;;; The first step toward a snapshot (save-and-die): the glass desk and vessel's app, from source, in the
;;;; native image.  No media player and no SSH, which the phone's world has and this first cut does not need.
;;;; The platform is vessel's ios.lisp: its pseudo-syscalls 1001-1012 are the same contract the Mac window
;;;; answers (host/macos/modus-ui-mac.m), so the desk runs unchanged.

(defvar *kiln-root* (let ((r (modus-int::%cli-getenv "KILN_ROOT")))
                      (if (and r (> (length r) 0)) r (error "KILN_ROOT is not set"))))
(defvar *kiln-ql* (modus-int::%cli-getenv "KILN_QL"))

;; Quicklisp's first, the workspace's repos after it (quicklisp has other libraries under some of our names).
(when (and *kiln-ql* (> (length *kiln-ql*) 0))
  (dolist (d (directory (concatenate 'string *kiln-ql* "/*/")))
    (push d asdf:*central-registry*)))
(dolist (repo '("glass" "cram" "gesso" "scribe" "brotli-pure" "pigment" "stencil" "png-pure" "webp-pure"
                "quill" "warren" "json-simple"
                ;; glass depends on cl-transport (its listeners), and glass/audio on reed; both take seal and natrium
                "cl-transport" "reed" "seal" "natrium"
                ;; the media player: warp's window over cassette (containers) and reel/reed (video and audio
                ;; decoders), glass's audio mixing it; Media's Stations are spool's radio
                "warp" "warp/glass" "warp/media" "cassette" "reel" "spool"
                ;; spool fetches its streams with weft's fetcher, which decodes zstd
                "weft" "zstd-pure"
                ;; Media's Documents tab reads PDFs with folio
                "folio"))
  (push (concatenate 'string *kiln-root* "/" repo "/") asdf:*central-registry*))

(defvar *desk-systems*
  '("glass/fb" "bordeaux-threads" "cram" "scribe" "gesso" "glass" "glass/text"
    "glass/desk" "glass/wm-core" "glass/mixer-desk" "glass/audio"
    ;; Media: Music (warp's player), Stations, Pictures, Documents
    "warp" "warp-glass" "reel" "reed" "cassette" "warp-media" "warp-media/glass"
    "spool" "glass/media-pictures" "glass/media-documents"
    ;; Files: warren, the column file browser
    "warren"
    ;; seal: its UTF-8 encoder is how ios-swift.lisp hands text to the native components
    "seal"))

(dolist (s *desk-systems*)
  (format t "~&kiln: ~A~%" s)
  (asdf:load-system s))

;; vessel: the platform (the same pseudo-syscalls on Mac as on the phone), then the app itself
;; vessel's sources: KILN_VESSEL (kiln mac build passes $VESSEL/src), else the checkout beside kiln -- as
;; boot/ios-world.lisp has it
(defvar *kiln-vessel* (let ((v (modus-int::%cli-getenv "KILN_VESSEL")))
                        (if (and v (> (length v) 0)) v (concatenate 'string *kiln-root* "/vessel/src"))))
(load (concatenate 'string *kiln-vessel* "/ios.lisp"))
;; ios.lisp makes the desk a RACK, the phone's layout, where a tap on empty space does nothing (the root
;; menu is a long press there).  A Mac has a pointer and floating windows: a tap on the desktop opens the
;; root menu, as on the desk everywhere else.  Set after ios.lisp, before app.lisp reads it.
(setq *kiln-desk-layout* :float)
(load (concatenate 'string *kiln-vessel* "/app.lisp"))
;; FILES: warren in a desk window, rooted at home (vessel's mac-files.lisp, the phone's files.lisp for a Mac)
(load (concatenate 'string *kiln-vessel* "/mac-files.lisp"))
;; A Mac has a person's home: Media offers their Music, Movies, Downloads and home at its root, and its + opens
;; any folder where it is (kept as a place) rather than copying files into the app's own.
(setq *kiln-home-places* t)
;; ...and its windows are wide as a rule: a film shares Media's window with the tabs, the transport and the list,
;; where a turned phone gives it the whole screen (THEATER)
(setf glass.desk::*media-theater* nil
      warp-media-glass:*theater* nil)

;; THE NATIVE BRIDGES, as the phone's world has them (boot/ios-world.lisp): the wire format (modus net/term.lisp),
;; the Objective-C runtime (ios-objc.lisp, pseudo-syscall 1040), Lisp-calls-Swift (ios-swift.lisp, 1060: on the
;; Mac its functions are modus's host/macos/swift/, the same names), and the storybook over them.
(defvar *kiln-modus* (let ((m (modus-int::%cli-getenv "KILN_MODUS")))
                       (if (and m (> (length m) 0)) m (concatenate 'string *kiln-root* "/modus"))))
(defvar *term-cursor* (make-array 8 :element-type '(unsigned-byte 8) :initial-element 0))
(defun decode-ptr-addr ()
  (+ (modus-int::%gc-word-of *term-cursor* (modus-int::%conv-addr #x100050A0)) 7))
(load (concatenate 'string *kiln-modus* "/net/term.lisp"))
(load (concatenate 'string *kiln-vessel* "/ios-objc.lisp"))
(load (concatenate 'string *kiln-vessel* "/ios-swift.lisp"))
;; C FROM LISP (modus's C-CALL): the frameworks called from Lisp -- Metal (gpu.lisp), VideoToolbox, MediaPlayer,
;; GameController, UserNotifications, CoreLocation, CoreMotion, WatchConnectivity.  Before them all: it pushes
;; :KILN-C, which their Apple sections are read under
(load (concatenate 'string *kiln-vessel* "/darwin-c.lisp"))
;; the Mac's own: the window's title, chrome and size (modus's host/macos/swift/MacWindow.swift)
(load (concatenate 'string *kiln-vessel* "/mac-window.lisp"))
;; ...and where the app was built with no Apple tool (modus's mvm/build-mac-app.lisp), the window itself, its input,
;; its menus and the calls above, made here in Lisp (vessel's mac-host.lisp); elsewhere it leaves them to the host
(load (concatenate 'string *kiln-vessel* "/mac-host.lisp"))
;; ...and there, the native components over the desk, AppKit's, from Lisp (vessel's mac-ui.lisp)
(load (concatenate 'string *kiln-vessel* "/mac-ui.lisp"))
(load (concatenate 'string *kiln-vessel* "/mac-ui2.lisp"))
;; ...the files (Application Support, open panels) and Bluetooth LE, there too (mac-services.lisp, darwin-ble.lisp)
(load (concatenate 'string *kiln-vessel* "/mac-services.lisp"))
(load (concatenate 'string *kiln-vessel* "/darwin-ble.lisp"))
;; ...and the app-grade kit there (ios-native.lisp's app_* calls): navigation, tables, the browser, from Lisp
(load (concatenate 'string *kiln-vessel* "/ios-native.lisp"))
(load (concatenate 'string *kiln-vessel* "/mac-nav.lisp"))
(load (concatenate 'string *kiln-vessel* "/mac-table.lisp"))
(load (concatenate 'string *kiln-vessel* "/mac-browser.lisp"))
;; the storybook's GPU and speech stories name these packages (their Swift halves are not on the Mac yet)
(load (concatenate 'string *kiln-vessel* "/gpu.lisp"))
(load (concatenate 'string *kiln-vessel* "/speech.lisp"))
;; the camera (modus's host/ios/swift/Camera.swift): the storybook's camera story names its package
(load (concatenate 'string *kiln-vessel* "/camera.lisp"))
;; Media's H.264 and HEVC in the platform's decoder (VideoToolbox, called from Lisp), reel where it declines
(load (concatenate 'string *kiln-vessel* "/native-video.lisp"))
;; ...scaled by the decoder to what Media's player holds (its frame pool's largest picture), as on the phone: a
;; full-size 1080p film ran even this desk's heap out (GC: HEAP EXHAUSTED, measured)
(setf kiln-native-video:*native-video-max* warp-media:*frame-pool-max*)
;; the microphone's samples (modus's host/ios/swift/Microphone.swift), for the storybook's microphone story
(load (concatenate 'string *kiln-vessel* "/microphone.lisp"))
;; Now Playing and the media keys (modus's host/ios/swift/NowPlaying.swift), for the storybook's playing story
(load (concatenate 'string *kiln-vessel* "/now-playing.lisp"))
(load (concatenate 'string *kiln-vessel* "/ios-storybook.lisp"))

(defun %kiln-mac-open (what)
  "A file or folder opened with the desk (the Finder's Open With, `open', dropped on the window), or a modus://
   link: a folder is opened in Media; a file, its folder opened there and, if Media plays it, played."
  (format t "~&kiln: opened ~A~%" what)
  (let* ((sym (find-symbol "*MEDIA-LIBRARY*" "GLASS.DESK"))
         (lib (and sym (boundp sym) (symbol-value sym))))
    (when (and lib (plusp (length what)) (char= (char what 0) #\/))
      (let ((dir (uiop:directory-exists-p what)))
        (cond (dir (warp-media:library-open lib dir))
              ((probe-file what)
               (warp-media:library-open lib (directory-namestring what))
               (when (warp-media:playable-p what)
                 (warp-media:play-path (warp-media:library-player lib) (probe-file what)))))))))

(defun kiln-mac-main ()
  "The desk in the window.  A restored snapshot calls this (see below); a source load calls it at once."
  (format t "~&kiln: the desk~%")
  ;; THE WINDOW, as the person asked for it at launch: KILN_MAC_TITLE, and KILN_MAC_CHROME (standard, hidden-title,
  ;; transparent or none).  Before the desk lays itself out, so it starts clear of a transparent bar.
  (let ((title (modus-int::%cli-getenv "KILN_MAC_TITLE"))
        (chrome (modus-int::%cli-getenv "KILN_MAC_CHROME")))
    (when (and chrome (> (length chrome) 0))
      (kiln-mac:window-chrome (intern (string-upcase chrome) :keyword)))
    (when (and title (> (length title) 0)) (kiln-mac:window-title title)))
  ;; KILN_STORYBOOK=1 opens the native components' storybook over the desk at start, as on the phone;
  ;; KILN_STORYBOOK=NAME opens it at the story NAME (mic, camera, ...)
  (let ((story (modus-int::%cli-getenv "KILN_STORYBOOK")))
    (when story
      (funcall (find-symbol "STORYBOOK" "KILN-STORYBOOK") (if (string= story "1") nil story))))
  ;; WHAT IS OPENED WITH THE DESK, or dropped on it: Media opens it where it is, and plays it
  ;; FILE > PRINT: the desk's window as it looks
  (let ((file (kiln-mac:menu "File")))
    (kiln-mac:menu-item file "Print..." (lambda () (kiln-mac:print-window "Desk")) :key "p"))
  (kiln-mac:on-open #'%kiln-mac-open)
  ;; A FILE DROPPED ON THE DESK is shown in Files (warren), its folder open and it selected
  (kiln-mac:on-drop (lambda (path) (format t "~&kiln: dropped ~A~%" path) (kiln-files:reveal path)))
  (kiln-app-main :top 0 :media t))

;; KILN_CORE=PATH: compile the loaded world to native code and SAVE it, rather than run the desk: a later
;; run starts from the snapshot (modus --core PATH, then (kiln-mac-main)).  The same steps as kiln ios's
;; boot/ios-world.lisp.  Without KILN_CORE the desk starts now.
(let ((core (modus-int::%cli-getenv "KILN_CORE")))
  (if (and core (> (length core) 0))
      (let ((r (modus-int::%jit-eager-all)))
        (format t "~&kiln: compiled ~D functions in ~D modules, ~D left to the interpreter~%"
                (first r) (second r) (third r))
        (format t "~&kiln: saving ~A~%" core)
        (progn
          ;; C calls keep what they looked up, this process's: the saved world looks again where it runs
          (let ((f (find-symbol "FORGET-PROCESS" "KILN-C"))) (when f (funcall f)))
          (save-and-die core)))
      (kiln-mac-main)))
