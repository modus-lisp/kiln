;;;; watch-world.lisp — the world a real watch carries: the storybook of its native components, slim.
;;;;
;;;;   KILN_ROOT=… KILN_MODUS=… KILN_VESSEL=… KILN_CORE=out.core  modus --script boot/watch-world.lisp
;;;;
;;;; Run by `kiln ios watch-device' under the macOS build of the SAME modus image the watch app contains (the
;;;; compact, arm64_32-placed layout: modus docs/macos-hosting.md, "On a real watch").  The phone's world
;;;; (ios-world.lisp) is 200 MB of snapshot -- glass, its fonts, the codecs, TLS -- and a watch app gets ~300 MB
;;;; in all.  This one is modus and the little the components need, all Lisp: the term codec, seal's UTF-8 (its
;;;; package and port.lisp, not its crypto), the components' calls (ios-swift.lisp's names) made by darwin-ui.lisp on
;;;; watchOS's own UIKit through C (darwin-c.lisp), the screen (darwin-host.lisp), the loop (watch.lisp) and the watch
;;;; storybook.  Compiled to native code here, saved when KILN_CORE says where, and restored on the watch, as the
;;;; phone's is.  Without KILN_CORE it only loads: a check that every file reads.

(defun %kiln-env (name &optional default)
  (let ((v (modus-int::%cli-getenv name)))
    (if (and v (> (length v) 0)) v (or default (error "~A is not set" name)))))

(defvar *kiln-root* (%kiln-env "KILN_ROOT"))
(defvar *kiln-modus* (%kiln-env "KILN_MODUS" (concatenate 'string *kiln-root* "/modus")))
(defvar *kiln-vessel* (%kiln-env "KILN_VESSEL" (concatenate 'string *kiln-root* "/vessel/src")))

;; THE WIRE FORMAT (modus net/term.lisp), with a read cursor of ours, as ios-world.lisp has it.
(defvar *term-cursor* (make-array 8 :element-type '(unsigned-byte 8) :initial-element 0))
(defun decode-ptr-addr ()
  (+ (modus-int::%gc-word-of *term-cursor* (modus-int::%conv-addr #x100050A0)) 7))
(load (concatenate 'string *kiln-modus* "/net/term.lisp"))

;; seal's UTF-8, which the components' text goes through: its packages and port.lisp, plain CL, alone.
(load (concatenate 'string *kiln-root* "/seal/src/packages.lisp"))
(load (concatenate 'string *kiln-root* "/seal/src/port.lisp"))

;; the loop and the pseudo-syscall first: what follows calls %KILN-SYS and adds frame hooks
(load (concatenate 'string *kiln-vessel* "/watch.lisp"))
(load (concatenate 'string *kiln-vessel* "/ios-objc.lisp"))
(load (concatenate 'string *kiln-vessel* "/ios-swift.lisp"))
;; C from Lisp, then the screen and the components made with it (no Swift: the calls ios-swift.lisp names are these)
(load (concatenate 'string *kiln-vessel* "/darwin-c.lisp"))
(load (concatenate 'string *kiln-vessel* "/darwin-host.lisp"))
(load (concatenate 'string *kiln-vessel* "/darwin-ui.lisp"))
;; the watch's motion (CoreMotion through darwin-c.lisp, as the phone's), for the storybook's motion story
(load (concatenate 'string *kiln-vessel* "/motion.lisp"))
(load (concatenate 'string *kiln-vessel* "/sound.lisp"))
(load (concatenate 'string *kiln-vessel* "/link.lisp"))
(load (concatenate 'string *kiln-vessel* "/watch-storybook.lisp"))

(let ((r (modus-int::%jit-eager-all)))
  (format t "~&kiln: compiled ~D functions in ~D modules, ~D left to the interpreter~%"
          (first r) (second r) (third r)))

(let ((core (modus-int::%cli-getenv "KILN_CORE")))
  (when (and core (plusp (length core)))
    (format t "~&kiln: saving ~A~%" core)
    (save-and-die core)))
