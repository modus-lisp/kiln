;;;; test/mac-app-ui-pages.lisp -- the storybook's pages 3 to 7 (and the eighth's pickers) on the Mac, as
;;;; test/ios-sim-ui.sh checks them on the phone: mac-app-ui.lisp's runner, more steps.  Load it after mac-app-ui.lisp;
;;;; MAC_UI_SUITE=storybook-more.
;;;;
;;;; Where the Mac differs from the phone (ModusSwiftMac2.swift's choices, kept by vessel's mac-ui2.lisp), the Mac's
;;;; is what is checked: a sheet has a Done of its own; tabs are an NSTabView's; a navigation stack's back button is
;;;; "‹ Back"; a split view shows both columns at once; the safe area's top is 0; a context menu is a right click's.
;;;; And as the runner does for a table and a stepper, what cannot be clicked in a window that is never key (a menu's
;;;; item, a popup's choice, the colour panel's) is done as its click does it: the item's action sent.

(in-package #:kiln-mac-test)

(defmacro with-objects-test ((&rest bindings) &body body)
  `(let ,bindings (unwind-protect (progn ,@body) (mapc #'kiln-c:objc-release (list ,@(mapcar #'first bindings))))))

;;; ---- helpers -------------------------------------------------------------------------------------------------------

(defvar *places* (make-hash-table :test 'equal) "a view's text: where it was (x y), its centre in the window's view")

(defun %center (text)
  "The centre of the visible view that says TEXT, in the window's view (y down), or NIL."
  (let ((v (find-view text)) (root (kiln-mac-host:root-view)))
    (when v
      (multiple-value-bind (bx by bw bh) (main v "bounds" :doubles)
        (main v "convertPoint:toView:" :doubles (+ bx (/ bw 2)) (+ by (/ bh 2)) root)))))

(defun remember (text)
  (list :call (lambda ()
                (let ((at (multiple-value-list (%center text))))
                  (if (first at)
                      (setf (gethash text *places*) at)
                      (fail (format nil "nothing to remember: ~a" text)))))))

(defun moved (text axis test what)
  "A step: the view that says TEXT has moved along AXIS (0 x, 1 y) since REMEMBER, as TEST (of then, now) wants."
  (list :call (lambda ()
                (let ((then (nth axis (gethash text *places*))) (now (nth axis (multiple-value-list (%center text)))))
                  (if (and then now (funcall test then now))
                      (ok (format nil "~a: ~a from ~,1f to ~,1f" what text then now))
                      (fail (format nil "~a: ~a at ~a, then ~a" what text then now)))))))

(defun check (what fn)
  "A step: FN true, or a failure named WHAT."
  (list :call (lambda () (if (ignore-errors (funcall fn)) (ok what) (fail what)))))

(defun %root-window () (main (kiln-mac-host:root-view) "window" :pointer))

(defun drag-at (x y dx dy &optional (steps 8))
  "A drag from X Y (points from the top left of the window's view), DX DY on."
  (let ((root (kiln-mac-host:root-view)))
    (multiple-value-bind (wx wy) (main root "convertPoint:toView:" :doubles (float x 1d0) (float y 1d0) 0)
      (let ((window (main root "window" :pointer)))
        (%mouse window wx wy 1)
        (loop for i from 1 to steps
              do (%mouse window (+ wx (* dx (/ i steps))) (- wy (* dy (/ i steps))) 6))
        (%mouse window (+ wx dx) (- wy dy) 2)))))

(defun drag-in-from-edge (text)
  "A drag in from the window's left edge, at the height of the view that says TEXT, 200 points right.  Posted at 30
   points in the window's coordinates, it comes to the app about 13 points further left (17: inside the 24 an edge
   drag starts in) -- and one posted nearer the edge than that lands on the window's frame, and resizes it."
  (let* ((v (find-view text)) (window (main v "window" :pointer)))
    (multiple-value-bind (wx wy) (%in-window v 0.5 0.5)
      (declare (ignore wx))
      (%mouse window 30d0 wy 1)
      (loop for i from 1 to 8 do (%mouse window (+ 30d0 (* 25 i)) wy 6))
      (%mouse window 230d0 wy 2))))

(defun hover-at (x y)
  "The pointer moved to X Y of the window's view."
  (let ((root (kiln-mac-host:root-view)))
    (multiple-value-bind (wx wy) (main root "convertPoint:toView:" :doubles (float x 1d0) (float y 1d0) 0)
      (let ((window (main root "window" :pointer)))
        (%post (main (%cls "NSEvent")
                     "mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:"
                     :retained 5 wx wy 0 0d0 (main window "windowNumber" :s64) 0 0 0 0d0))))))   ; mouse moved

(defun scroll-to (scroll x)
  "SCROLL's live scroll left at X, as a trackpad's swipe leaves it: the clip moved there, and the scroll's end posted
   (NSScrollViewDidEndLiveScrollNotification) -- what a swipe does.  A trackpad's scroll events posted to an app that
   is not active do not move the view (tried: posted, sent to the window, given to scrollWheel:)."
  (let ((clip (main scroll "contentView" :pointer)))
    (main clip "setBoundsOrigin:" :void (float x 1d0) 0d0)
    (main scroll "reflectScrolledClipView:" :void clip)
    (main (main (%cls "NSNotificationCenter") "defaultCenter" :pointer) "postNotificationName:object:" :void
          (kiln-c:c-variable "NSScrollViewDidEndLiveScrollNotification") scroll)))

(defun %clip-x (scroll) (nth-value 0 (main (main scroll "contentView" :pointer) "bounds" :doubles)))

(defun %menu-of-view (text)
  (let ((v (find-view text))) (and v (let ((m (main v "menu" :pointer))) (and (plusp m) m)))))

(defun %choose (menu index)
  "MENU's item INDEX chosen, as a click on it does: its action sent (and the menu closed, if it is open)."
  (main menu "performActionForItemAtIndex:" :void index)
  (main menu "cancelTracking" :void))

(defun %edit-menu ()
  (loop for h being the hash-keys of kiln-mac-ui::*edit-menus* using (hash-value menu)
        when (kiln-mac-ui::%view h) return menu))

(defun %close-panel (class)
  (dolist (w (let ((a (main (main (%cls "NSApplication") "sharedApplication" :pointer) "windows" :retained)))
               (prog1 (loop for i below (main a "count" :u64) collect (main a "objectAtIndex:" :pointer i))
                 (kiln-c:objc-release a))))
    (when (%kind-p w class) (main w "orderOut:" :void 0))))

(defun %sheet-panel ()
  "The Open panel on the window as a sheet, or NIL."
  (let ((sheet (main (%root-window) "attachedSheet" :pointer)))
    (and (plusp sheet) (%kind-p sheet "NSOpenPanel") sheet)))

;;; A STEP KIND OF THIS FILE'S: (:until FN SECONDS WHAT) waits until FN is true, a frame at a time -- PASS WHAT, or
;;; FAIL it after SECONDS.  The rest go to the runner's own %STEP.
(defvar *base-step* (fdefinition '%step))

(defun %step (step frame)
  (if (eq (first step) :until)
      (destructuring-bind (fn seconds what) (rest step)
        (cond ((ignore-errors (funcall fn)) (ok what) t)
              ((> frame (%frames seconds)) (fail what) t)))
      (funcall *base-step* step frame)))

(defun until (what fn &optional (seconds 3)) (list :until fn seconds what))

(defun %swift (name &rest args) (apply #'kiln-swift:swift-call name args))

;;; ---- the suite ------------------------------------------------------------------------------------------------------

(defvar *win* (make-array 2 :initial-element nil) "window_new's window, and what its events said")

(defsuite "storybook-more"
  '(:expect "storybook" 10)
  '(:tap "next") '(:expect "segment")
  ;; the third page: an action sheet, a search bar, a toolbar, a picker, a blur, a pan, a grid, a menu, a colour well
  '(:tap "next") '(:expect "show sheet")
  '(:tap "sheet") '(:expect "show sheet")
  '(:tap "show sheet") '(:expect "Mail")
  '(:tap "Mail") '(:expect "chose: Mail")
  '(:tap "toolbar") '(:expect "tapped: nothing")
  '(:tap "bold") '(:expect "tapped: bold")
  '(:tap "italic") '(:expect "tapped: italic")
  '(:tap "search") '(:expect "put")
  '(:tap "put") '(:expect "text: hello")
  '(:tap "picker") '(:expect "colour: red")
  '(:tap "select blue") '(:expect "colour: blue")
  (list :call (lambda () (let ((p (find-class "NSPopUpButton")))       ; green chosen from the popup, as a click does
                           (main p "selectItemAtIndex:" :void 1)
                           (main p "sendAction:to:" :bool (main p "action" :pointer) (main p "target" :pointer)))))
  '(:expect "colour: green")
  '(:tap "blur") '(:expect "blurred")
  '(:tap "pan") '(:expect "dragged: none")
  '(:drag "drag across me" 230 0) '(:expect-not "dragged: none")
  '(:tap "grid") '(:expect "tile 1")
  '(:tap "tile 3") '(:expect "tile: 3")
  '(:tap "menu") '(:expect "options")
  (list :call (lambda () (let ((p (find-view "options")))              ; "paste" (after the title item) chosen
                           (main p "selectItemAtIndex:" :void 2)
                           (main p "sendAction:to:" :bool (main p "action" :pointer) (main p "target" :pointer)))))
  '(:expect "chose: paste")
  '(:tap "color") '(:expect "color: #8A2BE2")
  '(:tap "set green") '(:expect "color: #00FF00")
  ;; the fourth page: navigation, a context menu, animation, shapes, a swipe, sharing, a sheet, a11y, feedback, a fade
  '(:tap "next") '(:expect "push")
  '(:tap "nav") '(:expect "push")
  '(:tap "push") '(:expect "adds: 0")
  '(:tap "add") '(:expect "adds: 1")
  '(:tap "push") '(:expect "step 2")
  '(:tap "pop") '(:expect "pops: 1")
  '(:tap "context") '(:expect "hold for a menu")
  (list :call (lambda () (%choose (%menu-of-view "hold for a menu") 1)))   ; a right click's menu: "delete"
  '(:expect "menu: delete")
  '(:tap "animate") '(:expect "move me")
  (remember "move me")
  '(:tap "move") '(:wait 1)
  (moved "move me" 0 #'< "animated")
  '(:tap "shapes") '(:expect "two shapes")
  (check "shapes: two CAShapeLayers on screen"
         (lambda () (>= (count-if (lambda (v) (let ((l (main v "layer" :pointer)))
                                                (and (plusp l)
                                                     (let ((subs (main l "sublayers" :pointer)))
                                                       (and (plusp subs) (plusp (main subs "count" :u64))
                                                            (main (main subs "objectAtIndex:" :pointer 0) "isKindOfClass:"
                                                                  :bool (%cls "CAShapeLayer")))))))
                                  (remove-if-not #'%visible-p (%all-views)))
                        2)))
  '(:tap "swipe") '(:expect "swipe me left")
  '(:drag "swipe me left" -200 0) '(:expect "swiped: left")
  '(:tap "buzz") '(:expect "buzzed: none")
  '(:tap "heavy") '(:expect "buzzed: heavy")
  '(:tap "a11y") '(:expect "custom name")
  '(:tap "fade") '(:expect "fade it")
  '(:expect "faded: no")
  '(:tap "fade it") '(:wait 1)
  '(:expect "faded: yes")
  '(:tap "modal") '(:expect "open modal")
  '(:tap "open modal") '(:expect "inside the sheet")
  '(:tap "done") '(:expect "dismissed: yes")
  '(:expect-not "inside the sheet")
  '(:tap "open modal") '(:expect "inside the sheet")                  ; the sheet's own Done: the phone's drag away
  '(:tap "Done") '(:expect-not "inside the sheet")
  '(:tap "share") '(:expect "share now")
  '(:tap "share now") '(:expect "share: none yet")
  ;; the fifth page: paging, rows' actions, an announcement, a tab view, a navigation stack
  '(:tap "next") '(:expect "page 1")
  '(:tap "paging") '(:expect "at page 1")
  (list :call (lambda () (scroll-to (find-class "NSScrollView") 410)))   ; past the second page's start
  '(:expect "at page 2")
  (until "paging: settled on the second page" (lambda () (= 350 (round (%clip-x (find-class "NSScrollView"))))))
  '(:tap "rows") '(:expect "mail 1")
  '(:tap "announce") '(:expect "announced: no")
  '(:tap "say it") '(:expect "announced: yes")
  '(:tap "tabctl") '(:expect "open tabs")
  '(:tap "open tabs") '(:expect "home tab")
  '(:tap-class "NSTabView" 0.55 0.03)                                  ; its second tab, "search"
  '(:expect "search tab")
  '(:expect "last tab: search")
  '(:tap "dismiss") '(:expect-not "search tab")
  '(:tap "navctl") '(:expect "open nav")
  '(:tap "open nav") '(:expect "root view")
  '(:tap "push view") '(:expect "second view")
  '(:expect-not "root view")
  '(:tap "‹ Back") '(:expect "root view")
  '(:expect-not "second view")
  '(:tap "dismiss") '(:expect "closed: yes")
  '(:expect-not "root view")
  ;; the sixth page: attributed text, a text style, the safe area, parallax, zoom, drawn images, sections, pages
  '(:tap "next") '(:expect "underlined text")
  (check "attributed: underlined"
         (lambda () (let ((s (main (find-view "underlined text") "attributedStringValue" :pointer)))
                      (plusp (main (main s "attribute:atIndex:effectiveRange:" :pointer
                                         (kiln-c:c-variable "NSUnderlineStyleAttributeName") 0 0)
                                   "integerValue" :s64)))))
  '(:tap "dynamic") '(:expect "dynamic title")
  '(:tap "safe") '(:expect "no inset")                                 ; a Mac window has no notch
  '(:tap "parallax") '(:expect "parallax card")
  (remember "parallax card")
  (list :call (lambda () (hover-at 1200 750)))
  '(:wait 0.5)
  (moved "parallax card" 0 #'< "leaned towards the pointer")
  '(:tap "zoom") '(:expect "zoom: 100")
  '(:expect "zoom me")
  '(:tap "drawn")
  (check "drawn: an image 120 points square"
         (lambda () (let ((v (find-class "NSImageView")))
                      (and v (plusp (main v "image" :pointer))
                           (= 120 (round (third (multiple-value-list (main v "frame" :doubles)))))))))
  '(:tap "sections") '(:expect "today")
  '(:select-row 6) '(:expect "selected: 5")                            ; rows 0 and 4 are the headers
  '(:tap "pagevc") '(:expect "open pages")
  '(:tap "open pages") '(:expect "pager 1")
  '(:drag "pager 1" -200 0) '(:expect "pager 2")
  '(:tap "done pages") '(:expect "closed: yes")
  '(:expect-not "pager 2")
  '(:tap "file")
  (check "file: an image shown from a PNG"
         (lambda () (let ((v (find-class "NSImageView")))
                      (and v (plusp (main v "image" :pointer))
                           (probe-file (format nil "~astorybook-shape.png"
                                               (%text (kiln-c:c-call "NSTemporaryDirectory" :pointer))))))))
  ;; the seventh page: editing, an edit menu, a popover, a split view, gravity, the keyboard, pickers, a collection
  '(:tap "next") '(:expect "edit rows")
  '(:tap "edit rows") '(:wait 1)
  '(:expect "item 1")
  '(:tap "editmenu") '(:expect "long press for edit menu")
  '(:press "long press for edit menu") '(:wait 1) '(:release) '(:wait 0.5)
  (list :call (lambda () (%choose (%edit-menu) 1)))                    ; its "paste"
  '(:expect "edit: paste")
  '(:tap "popover") '(:expect "show popover")
  '(:tap "show popover") '(:expect "in the popover")
  (list :call (lambda () (main (find-view "done popover") "performClick:" :void 0)))   ; a popover not key: no click
  '(:expect "popover: closed")
  '(:expect-not "in the popover")
  '(:tap "split") '(:expect "show split")
  '(:tap "show split") '(:expect "secondary view")
  '(:expect "primary view")                                            ; side by side
  '(:tap "done split") '(:expect-not "primary view")
  '(:expect "show split")
  '(:tap "dynamics") '(:expect "drop me")
  (remember "drop me")
  '(:tap "drop") '(:wait 2)
  (moved "drop me" 1 #'< "fell")
  '(:tap "keyboard") '(:expect "bottom field")
  (remember "bottom field")
  '(:tap "pretend keyboard up") '(:wait 1)
  (moved "bottom field" 1 #'> "lifted clear of the keyboard")
  '(:tap "pretend keyboard down") '(:wait 1)
  (moved "bottom field" 1 (lambda (a b) (< (abs (- a b)) 0.5)) "back where it was")
  '(:tap "files") '(:expect "open files")
  '(:tap "open files")
  (until "open panel up, a sheet on the window" #'%sheet-panel 6)
  (list :call (lambda () (main (%sheet-panel) "cancel:" :void 0)))   ; its Cancel (out of process: not in the tree)
  (until "open panel closed by Cancel" (lambda () (null (%sheet-panel))) 5)
  '(:expect "open files")
  '(:tap "collection") '(:expect "alpha")
  '(:tap "b2") '(:expect "tile: 5")
  '(:expect "beta")
  '(:tap "photos") '(:expect "pick photo")
  '(:tap "pick photo")
  (until "open panel up, for an image" #'%sheet-panel 6)
  (list :call (lambda () (main (%sheet-panel) "cancel:" :void 0)))
  (until "open panel closed by Cancel" (lambda () (null (%sheet-panel))) 5)
  '(:expect "pick photo")
  ;; the eighth page's stories that are this file's: an edge pan, input keys, the colour and font panels
  '(:tap "next") '(:expect "tap this label")
  '(:tap "edge") '(:expect "edge: no")
  (list :call (lambda () (drag-in-from-edge "edge: no")))
  '(:expect "edge: yes")
  '(:tap "keys") '(:expect "typed: nothing")
  '(:tap "2") '(:expect "typed: 2")
  '(:tap "3") '(:expect "typed: 23")
  '(:tap "colors") '(:expect "color: none")
  '(:tap "pick color")
  (check "colour panel up" (lambda () (main (main (%cls "NSColorPanel") "sharedColorPanel" :pointer) "isVisible" :bool)))
  (list :call (lambda () (let ((panel (main (%cls "NSColorPanel") "sharedColorPanel" :pointer)))
                           ;; a colour picked, as the panel's own click does: the colour set, its action sent
                           (with-objects-test ((c (main (%cls "NSColor") "systemRedColor" :retained)))
                             (main panel "setColor:" :void c))
                           (main (main (%cls "NSApplication") "sharedApplication" :pointer) "sendAction:to:from:" :bool
                                 (kiln-c:objc-sel "act:") (kiln-mac-ui::%target) panel))))
  '(:expect "color: picked")
  (list :call (lambda () (%close-panel "NSColorPanel")))
  '(:tap "fonts") '(:expect "font: none")
  '(:tap "pick font")
  (check "font panel up" (lambda () (main (main (%cls "NSFontPanel") "sharedFontPanel" :pointer) "isVisible" :bool)))
  (list :call (lambda () (main (main (%cls "NSFontManager") "sharedFontManager" :pointer) "sendAction" :bool)))
  '(:expect "font: picked")
  (list :call (lambda () (%close-panel "NSFontPanel")))
  ;; MacChrome.swift's: another window, glass
  (list :call (lambda ()
                (let ((w (kiln-mac::new-window "more windows" 360 240)))
                  (setf (svref *win* 0) w)
                  (kiln-swift:on-event :winclose w (lambda (v h) (declare (ignore v h)) (setf (svref *win* 1) :closed)))
                  (kiln-swift:on-event :winresize w (lambda (v h) (declare (ignore h)) (setf (svref *win* 1) v)))
                  (kiln-swift:ui-add w (kiln-swift:ui-label "in another window" 20 20 300 30)))))
  '(:expect "in another window")
  (list :call (lambda () (main (gethash (svref *win* 0) kiln-mac-ui::*windows*) "setContentSize:" :void 400d0 300d0)))
  '(:wait 0.3)
  (check "window resized: WINRESIZE 400 x 300" (lambda () (eql (svref *win* 1) (+ (* 400 65536) 300))))
  (list :call (lambda () (kiln-mac::window-retitle (svref *win* 0) "retitled")))
  (check "window retitled" (lambda () (string= "retitled" (%text (main (gethash (svref *win* 0) kiln-mac-ui::*windows*)
                                                                        "title" :pointer)))))
  (list :call (lambda () (main (gethash (svref *win* 0) kiln-mac-ui::*windows*) "performClose:" :void 0)))
  '(:expect-not "in another window")
  (check "window closed by its button: WINCLOSE" (lambda () (eq (svref *win* 1) :closed)))
  (list :call (lambda () (kiln-mac::window-show (svref *win* 0))))
  '(:expect "in another window")
  (list :call (lambda () (kiln-mac::window-hide (svref *win* 0))))
  '(:expect-not "in another window")
  (list :call (lambda ()
                (let ((g (kiln-mac::glass-panel 500 300 300 120 :tint #x3366ff40)))
                  (kiln-swift:ui-add g (kiln-swift:ui-label "on glass" 16 16 200 30))
                  (setf (svref *win* 0) g))))
  '(:expect "on glass")
  (check "glass: the label inside the panel, from its top left"
         (lambda () (multiple-value-bind (x y) (%center "on glass") (and (< 510 x 720) (< 310 y 350)))))
  (list :call (lambda () (kiln-swift:ui-remove (svref *win* 0))))
  '(:expect-not "on glass"))

