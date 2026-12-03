;;;; test/mac-app-ui.lisp -- drive the Mac app's native components from inside it, and check what they show: the Mac's
;;;; counterpart of test/ios-sim-ui.sh, for the app kiln mac build --no-tools makes (vessel's mac-host.lisp and
;;;; mac-ui.lisp).  Clicks and keys are posted to the app as the window server's would be, through AppKit's own
;;;; dispatch; what is on the screen is read from the window's views (a label's text, a button's title, an
;;;; accessibility label).  No screen recording, no accessibility permission: it needs neither.
;;;;
;;;;   loaded into the app before its entry, with the storybook open (KILN_STORYBOOK=1):
;;;;     Contents/Resources/modus.args:  --core @../Resources/kiln.core --load PATH/test/mac-app-ui.lisp
;;;;                                     --load @../Resources/run.lisp
;;;;   MAC_UI_SUITE=storybook (the default) or another suite; MAC_UI_EXIT=1 quits the app at the end, its exit code
;;;;   the number of failures.  The suites: storybook (its first two pages) and services, here; storybook-more (pages 3
;;;;   to 8, more windows, glass) in mac-app-ui-pages.lisp; native and native-more (the app-grade kit: navigation,
;;;;   tables, the browser, forms) in mac-app-ui-native.lisp -- load those after this file.
;;;;
;;;; Each line is PASS or FAIL and what; the last, "== N passed, M failed".  A step that waits waits up to a few
;;;; seconds, frame by frame -- the app runs on as it waits.

(defpackage #:kiln-mac-test (:use #:cl))
(in-package #:kiln-mac-test)

(defmacro main (object selector return &rest args) `(kiln-c:objc-send-main ,object ,selector ,return ,@args))
(defun %cls (name) (kiln-c:objc-class name))
(defun %text (ns) (if (zerop ns) "" (kiln-c:c-string (kiln-c:objc-send ns "UTF8String" :pointer))))
(defun %kind-p (v class) (main v "isKindOfClass:" :bool (%cls class)))

;;; ---- what is on the screen -----------------------------------------------------------------------------------------

(defun %subviews (v)
  (let ((a (main v "subviews" :retained)))
    (prog1 (loop for i below (main a "count" :u64) collect (main a "objectAtIndex:" :pointer i))
      (kiln-c:objc-release a))))

(defun %visible-p (v)
  (and (not (main v "isHiddenOrHasHiddenAncestor" :bool)) (plusp (main v "window" :pointer))))

(defun %texts-of (v)
  "What V says: a text field's text, a button's title, a segmented control's labels, its accessibility label."
  (let ((out '()))
    (flet ((add (ns) (let ((s (%text ns))) (when (plusp (length s)) (push s out)))))
      (cond ((%kind-p v "NSTextField") (add (main v "stringValue" :pointer))
             (when (main v "isEditable" :bool) (add (main v "placeholderString" :pointer))))
            ((%kind-p v "NSPopUpButton") (add (main v "titleOfSelectedItem" :pointer)))
            ((%kind-p v "NSButton") (add (main v "title" :pointer)))
            ((%kind-p v "NSTextView") (add (main v "string" :pointer)))
            ((%kind-p v "NSSegmentedControl")
             (dotimes (i (main v "segmentCount" :s64)) (add (main v "labelForSegment:" :pointer i)))))
      (add (main v "accessibilityLabel" :pointer)))
    out))

(defun %all-views (&optional (root (kiln-mac-host:root-view)))
  "ROOT and everything in it, depth first; and the windows' other content (sheets, popovers, more windows)."
  (let ((out '()))
    (labels ((walk (v) (push v out) (mapc #'walk (%subviews v))))
      (walk root)
      ;; the app's other windows: sheets, panels, popovers
      (let ((windows (main (main (%cls "NSApplication") "sharedApplication" :pointer) "windows" :retained)))
        (dotimes (i (main windows "count" :u64))
          (let* ((w (main windows "objectAtIndex:" :pointer i)) (c (main w "contentView" :pointer)))
            (when (and (plusp c) (/= c root) (main w "isVisible" :bool)) (walk c))))
        (kiln-c:objc-release windows)))
    (nreverse out)))

(defun find-view (text &key (exact t))
  "The first visible view that says TEXT (or, EXACT nil, says something containing it), or NIL."
  (dolist (v (%all-views))
    (when (and (%visible-p v)
               (some (lambda (s) (if exact (string= s text) (search text s))) (%texts-of v)))
      (return v))))

;;; ---- clicks and keys, posted --------------------------------------------------------------------------------------

(defun %post (event)
  (main (main (%cls "NSApplication") "sharedApplication" :pointer) "postEvent:atStart:" :void event 0)
  (kiln-c:objc-release event))

(defun %mouse (window wx wy type)
  "A left-button event of TYPE (1 down, 2 up) at WX WY in WINDOW's coordinates."
  (%post (main (%cls "NSEvent")
               "mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:"
               :retained type (float wx 1d0) (float wy 1d0) 0 0d0 (main window "windowNumber" :s64) 0 0 1 1d0)))

(defun %in-window (v fx fy)
  "The point FX, FY of the way across V (0 to 1, from its top left on the screen) in its window's coordinates."
  (multiple-value-bind (bx by bw bh) (main v "bounds" :doubles)
    (let ((y (if (main v "isFlipped" :bool) (+ by (* fy bh)) (+ by (* (- 1 fy) bh)))))
      (main v "convertPoint:toView:" :doubles (+ bx (* fx bw)) y 0))))

(defun click-view (v &optional (fx 0.5) (fy 0.5))
  "A click at FX, FY of the way across V (the middle): down, then up."
  (multiple-value-bind (wx wy) (%in-window v fx fy)
    (let ((window (main v "window" :pointer)))
      (%mouse window wx wy 1)
      (%mouse window wx wy 2))))

(defvar *held* nil "(window x y): where a press is held")

(defun press-view (v &optional (fx 0.5) (fy 0.5))
  (multiple-value-bind (wx wy) (%in-window v fx fy)
    (setf *held* (list (main v "window" :pointer) wx wy))
    (%mouse (first *held*) wx wy 1)))

(defun release () (when *held* (destructuring-bind (w x y) *held* (%mouse w x y 2)) (setf *held* nil)))

(defun drag-view (v dx dy &optional (steps 8))
  "A drag from V's middle, DX DY points (y down), in STEPS moves."
  (multiple-value-bind (wx wy) (%in-window v 0.5 0.5)
    (let ((window (main v "window" :pointer)))
      (%mouse window wx wy 1)
      (loop for i from 1 to steps
            do (%mouse window (+ wx (* dx (/ i steps))) (- wy (* dy (/ i steps))) 6))   ; NSEventTypeLeftMouseDragged
      (%mouse window (+ wx dx) (- wy dy) 2))))

(defun find-class (class &optional (n 0))
  "The N-th visible view of CLASS."
  (let ((all (remove-if-not (lambda (v) (and (%visible-p v) (%kind-p v class))) (%all-views))))
    (nth n all)))

(defun click-at (x y)
  "A click at X Y, points from the top left of the window's view."
  (let ((root (kiln-mac-host:root-view)))
    (multiple-value-bind (wx wy) (main root "convertPoint:toView:" :doubles (float x 1d0) (float y 1d0) 0)
      (let ((window (main root "window" :pointer)))
        (%mouse window wx wy 1)
        (%mouse window wx wy 2)))))

(defun type-text (text)
  "TEXT typed, a character a key: each a keyboard event carrying it, down then up."
  (let ((u (kiln-c:c-alloc 8)))
    (loop for ch across text
          do (dolist (down '(1 0))
               (let ((cg (kiln-c:c-call "CGEventCreateKeyboardEvent" :pointer 0 0 down)))
                 (kiln-c:c-set u 0 (char-code ch))
                 (kiln-c:c-call "CGEventKeyboardSetUnicodeString" :void cg 1 u)
                 (%post (main (%cls "NSEvent") "eventWithCGEvent:" :retained cg))
                 (kiln-c:c-call "CFRelease" :void cg))))
    (kiln-c:c-free u)))

;;; ---- the steps -----------------------------------------------------------------------------------------------------

(defvar *passed* 0)
(defvar *failed* 0)
(defun ok (what) (incf *passed*) (format t "~&PASS ~a~%" what))
(defun fail (what) (incf *failed*) (format t "~&FAIL ~a~%" what))

;;; A suite is a list of steps, each run in turn by the frame hook:
;;;   (:expect TEXT [seconds])      wait until a visible view says TEXT
;;;   (:expect-not TEXT [seconds])  wait until none does
;;;   (:tap TEXT)                   click the view that says TEXT (waiting for it, as :expect)
;;;   (:tap-at X Y)                 click there
;;;   (:type TEXT)                  type TEXT into whatever has the keyboard
;;;   (:tap-class CLASS [FX FY])     click the first visible view of CLASS, FX FY of the way across it
;;;   (:press TEXT) ... (:release)   a held press of the view that says TEXT
;;;   (:press-class CLASS FX FY)    a held press of the first visible view of CLASS, FX FY of the way across it
;;;   (:scroll-list ROW)            the first list scrolled until its row ROW (from 0) is in view, as a wheel would
;;;   (:select-row ROW)             the first list's row ROW chosen, as a click on it does
;;;   (:step DELTA)                 the first stepper moved DELTA increments, as a click on its arrows does
;;;
;;; THE LAST TWO ARE NOT CLICKS.  An app started from a shell is never the active app (macOS gives the keyboard only
;;; to what the person starts), so its window is never key; and a table and a stepper take no first click in a window
;;; that is not key.  So for them the test does what their click does -- the row selected, the value stepped and the
;;; action sent -- and what it checks is everything after: the event, the handler, the story's readout.
;;;   (:drag TEXT DX DY)            a drag from the view that says TEXT
;;;   (:wait SECONDS)
;;;   (:call FN)                    FN, once

(defvar *suites* (make-hash-table :test 'equal))
(defmacro defsuite (name &body steps) `(setf (gethash ,name *suites*) (list ,@steps)))

(defun %frames (seconds) (round (* 60 seconds)))

(defun %step (step frame)
  "Run STEP at its FRAME-th try: T when it is done (passed or failed), NIL to try again next frame."
  (destructuring-bind (op &optional a b &rest more) step
    (declare (ignore more))
    (ecase op
      (:expect (cond ((find-view a) (ok (format nil "on screen: ~a" a)) t)
                     ((> frame (%frames (or b 3))) (fail (format nil "not on screen: ~a" a)) t)))
      (:expect-not (cond ((not (find-view a)) (ok (format nil "gone: ~a" a)) t)
                         ((> frame (%frames (or b 3))) (fail (format nil "still on screen: ~a" a)) t)))
      (:tap (let ((v (find-view a)))
              (cond (v (click-view v) t)
                    ((> frame (%frames 3)) (fail (format nil "nothing to tap: ~a" a)) t))))
      (:tap-at (click-at a b) t)
      (:tap-class (let ((v (find-class a)))
                    (cond (v (if b (click-view v b (fourth step)) (click-view v)) t)
                          ((> frame (%frames 3)) (fail (format nil "no ~a to tap" a)) t))))
      (:press (let ((v (find-view a)))
                (cond (v (press-view v) t)
                      ((> frame (%frames 3)) (fail (format nil "nothing to press: ~a" a)) t))))
      (:release (release) t)
      (:select-row (let ((table (find-class "NSTableView")))
                     (cond (table (let ((set (main (%cls "NSIndexSet") "indexSetWithIndex:" :retained a)))
                                    (main table "selectRowIndexes:byExtendingSelection:" :void set 0)
                                    (kiln-c:objc-release set))
                                  t)
                           ((> frame (%frames 3)) (fail "no list to choose a row of") t))))
      (:step (let ((st (find-class "NSStepper")))
               (cond (st (main st "setDoubleValue:" :void (+ (main st "doubleValue" :double)
                                                               (* a (main st "increment" :double))))
                         (main st "sendAction:to:" :bool (main st "action" :pointer) (main st "target" :pointer))
                         t)
                     ((> frame (%frames 3)) (fail "no stepper") t))))
      (:press-class (let ((v (find-class a)))
                      (cond (v (press-view v b (fourth step)) t)
                            ((> frame (%frames 3)) (fail (format nil "no ~a to press" a)) t))))
      (:scroll-list (let ((table (find-class "NSTableView")))
                      (cond (table (main table "scrollRowToVisible:" :void a) t)
                            ((> frame (%frames 3)) (fail "no list to scroll") t))))
      (:drag (let ((v (find-view a)))
               (cond (v (drag-view v b (fourth step)) t)
                     ((> frame (%frames 3)) (fail (format nil "nothing to drag: ~a" a)) t))))
      (:type (type-text a) t)
      (:wait (>= frame (%frames a)))
      (:call (funcall a) t))))

(defun run-suite (name &key (exit (equal (modus-int::%cli-getenv "MAC_UI_EXIT") "1")))
  "Run the suite NAME, a step a frame (waiting where a step waits); report; quit with EXIT."
  (let ((steps (gethash name *suites*)) (frame 0) (hook nil) (settle 0))
    (format t "~&== suite ~a: ~d steps~%" name (length steps))
    (setf hook
          (lambda ()
            (cond ((< (incf settle) 4))                      ; a frame or two between steps: events delivered
                  ((null steps)
                   (setf cl-user::*kiln-frame-hooks* (remove hook cl-user::*kiln-frame-hooks*))
                   (format t "~&== ~d passed, ~d failed~%" *passed* *failed*)
                   (finish-output)
                   (when exit (kiln-c:c-call "exit" :void (min *failed* 255))))
                  ((handler-case (%step (first steps) (incf frame))
                     (serious-condition (e) (fail (format nil "~s: ~a" (first steps) e)) t))
                   (pop steps) (setf frame 0 settle 0)))))
    (push hook cl-user::*kiln-frame-hooks*)))

;;; ---- the storybook's first page, as test/ios-sim-ui.sh's suite_storybook has it ---------------------------------

(defsuite "storybook"
  '(:expect "storybook" 10)
  '(:expect "A plain label." 5)
  '(:tap "switch") '(:expect "off")
  '(:tap "button") '(:expect "tapped 0 times")
  '(:tap "tap me") '(:expect "tapped 1 times")
  '(:tap "tap me") '(:expect "tapped 2 times")
  '(:tap "slider") '(:expect "value 50")
  '(:tap "stack") '(:expect "third")
  '(:tap "scroll") '(:expect "item 1")
  '(:tap "image") '(:expect "star.fill")
  '(:tap "list") '(:expect "row 1")
  '(:expect-not "row 18" 1)                                        ; below the fold: its view is not made yet
  '(:scroll-list 17) '(:expect "row 18") '(:select-row 17) '(:expect "selected: row 18")
  '(:tap "text") '(:tap "type here") '(:type "Hi") '(:expect "Hi")
  '(:tap "done")
  ;; the second page
  '(:tap "next") '(:expect "segment")
  '(:tap "segment") '(:expect "selected: one")
  '(:tap "two") '(:expect "selected: two")
  '(:tap "progress") '(:expect "spinning")
  '(:tap "toggle") '(:expect "stopped")
  '(:tap "toggle") '(:expect "spinning")
  '(:tap "textview") '(:expect "chars: 34")
  '(:tap "stepper") '(:expect "value 50")
  '(:step 1) '(:expect "value 51")
  '(:step -1) '(:expect "value 50")
  '(:tap "pages") '(:expect "page 1")
  '(:tap "turn") '(:expect "page 2")
  '(:tap "date") '(:expect "seconds: 1000000000")
  '(:tap "hold") '(:expect "not held")
  '(:press "hold me") '(:wait 1) '(:release) '(:expect "held")
  '(:tap "alert") '(:expect "show alert")
  '(:tap "show alert") '(:expect "Delete")
  '(:tap "Delete") '(:expect "chose: Delete")
  '(:tap "tabs") '(:expect "tab: one")
  '(:tap "two") '(:expect "tab: two")
  '(:tap "refresh") '(:expect "refreshes: 0")
  '(:tap "pull") '(:expect "refreshes: 1"))

;;; ---- the services: files (mac-services.lisp) and Bluetooth (darwin-ble.lisp) --------------------------------------

(defun %octets (text) (coerce (seal:utf8-encode text) '(simple-array (unsigned-byte 8) (*))))

(defun %check-files ()
  (let* ((buf (make-array 1024 :element-type '(unsigned-byte 8)))
         (n (kiln-swift:swift-call "files_documents" buf 1024))
         (dir (seal:utf8-decode buf :end n)))
    (if (and (search "Application Support/org.modus-lisp.modus/Documents" dir) (probe-file (concatenate 'string dir "/")))
        (ok (format nil "files_documents: ~a" dir))
        (fail (format nil "files_documents: ~s" dir)))
    (let ((src (concatenate 'string dir "/mac-app-ui-a.txt")) (dst (concatenate 'string dir "/mac-app-ui-b.txt")))
      (with-open-file (o src :direction :output :if-exists :supersede) (write-string "hello" o))
      (when (probe-file dst) (delete-file dst))
      (let ((s (%octets src)) (d (%octets dst)))
        (if (and (= 1 (kiln-swift:swift-call "files_copy" s (length s) d (length d))) (probe-file dst))
            (ok "files_copy")
            (fail "files_copy")))
      (delete-file src)
      (ignore-errors (delete-file dst)))
    (if (gethash "ble_start" kiln-mac-host::*calls*) (ok "ble_* answered from Lisp") (fail "ble_* not answered from Lisp"))
    ;; the cameras, made from Lisp: listed (opening one would ask the person, so it is not opened here)
    (let ((here (funcall (find-symbol "%HERE-P" "KILN-CAMERA")))
          (names (funcall (find-symbol "CAMERA-NAMES" "KILN-CAMERA"))))
      (if here (ok (format nil "cameras from Lisp: ~s" names)) (fail "the camera is not Lisp's here")))))

(defun %sheet () (main (main (kiln-mac-host:root-view) "window" :pointer) "attachedSheet" :pointer))

(defsuite "services"
  '(:expect "storybook" 10)
  (list :call #'%check-files)
  ;; the folder panel: a sheet on the window (its contents are drawn out of process, so they are not read here)
  (list :call (lambda () (kiln-swift:swift-call "files_choose_folder" (%octets "") 0)))
  '(:wait 1.5)
  (list :call (lambda () (let ((sheet (%sheet)))
                           (if (and (plusp sheet) (main sheet "isKindOfClass:" :bool (%cls "NSOpenPanel")))
                               (ok "files_choose_folder: an open panel, as a sheet")
                               (fail "files_choose_folder: no sheet"))
                           (unless (zerop sheet)
                             (main (main (kiln-mac-host:root-view) "window" :pointer) "endSheet:returnCode:" :void sheet 0)))))
  '(:wait 1)
  (list :call (lambda () (if (zerop (%sheet)) (ok "the panel closed") (fail "the panel did not close")))))

;; start once the desk is up: after the entry has run (this file is loaded before it)
(let ((n 0) (hook nil))
  (setf hook (lambda ()
               (when (= (incf n) 30)
                 (setf cl-user::*kiln-frame-hooks* (remove hook cl-user::*kiln-frame-hooks*))
                 (let ((suite (modus-int::%cli-getenv "MAC_UI_SUITE")))
                   (run-suite (if (and suite (plusp (length suite))) suite "storybook"))))))
  (push hook cl-user::*kiln-frame-hooks*))
