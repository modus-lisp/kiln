;;;; test/mac-app-ui-native.lisp -- the app-grade components on a Mac (vessel's mac-nav.lisp, mac-table.lisp and
;;;; mac-browser.lisp: ios-native.lisp's app_* calls on AppKit), driven from inside the app as test/mac-app-ui.lisp
;;;; drives the rest: the storybook's last page, as test/ios-sim-ui.sh's suite_storybook checks it on the phone.  Load
;;;; it after mac-app-ui.lisp, and run with MAC_UI_SUITE=native.
;;;;
;;;; Where the Mac differs from the phone, what the Mac's NativeMac.swift did: Quick Look is a sheet closed by Done; the
;;;; back swipe is the back button; a bar menu is a pull-down button, its menu tracked by AppKit (so a choice is made
;;;; as the menu's item would make it: its action performed); a row's swipe actions are also its right-click menu's
;;;; items (chosen the same way); the status is a bar along the bottom, its text "Working   40%".

(in-package #:kiln-mac-test)

(defun %all-matching (pred)
  (remove-if-not (lambda (v) (and (%visible-p v) (funcall pred v))) (%all-views)))

(defun %says (text &key exact)
  (lambda (v) (some (lambda (s) (if exact (string= s text) (search text s))) (%texts-of v))))

(defun expect-containing (text)
  "A step: a visible view says something with TEXT in it (a text view's whole text, say)."
  `(:call ,(lambda () (if (%all-matching (%says text)) (ok (format nil "on screen, in: ~a" text))
                          (fail (format nil "not on screen, in: ~a" text))))))

(defun %perform-item (menu title)
  "MENU's item TITLE chosen, as a click on it does: T if there was one."
  (let ((i (kiln-c:objc-send menu "indexOfItemWithTitle:" :s64 (kiln-c:objc-string title))))
    (when (>= i 0) (main menu "performActionForItemAtIndex:" :void i) t)))

(defun choose-in-menu-button (label title)
  "A step: the pull-down button that says LABEL, its menu's item TITLE chosen."
  `(:call ,(lambda ()
             (let ((b (first (%all-matching (lambda (v) (and (%kind-p v "NSPopUpButton") (funcall (%says label :exact t) v)))))))
               (if (and b (%perform-item (main b "menu" :pointer) title))
                   (ok (format nil "chose ~a in ~a" title label))
                   (fail (format nil "no ~a in a menu button ~a" title label)))))))

(defun choose-in-row-menu (row title)
  "A step: the first list's row ROW, its right-click menu's item TITLE chosen."
  `(:call ,(lambda ()
             (let* ((table (find-class "NSTableView"))
                    (cell (and table (main table "viewAtColumn:row:makeIfNecessary:" :pointer 0 row 1)))
                    (menu (and cell (plusp cell) (main cell "menu" :pointer))))
               (if (and menu (plusp menu) (%perform-item menu title))
                   (ok (format nil "chose ~a in row ~d's menu" title row))
                   (fail (format nil "no ~a in row ~d's menu" title row)))))))

(defun set-field (placeholder text)
  "A step: the editable field whose placeholder is PLACEHOLDER given TEXT, as typing it would leave it."
  `(:call ,(lambda ()
             (let ((f (first (%all-matching (lambda (v) (and (%kind-p v "NSTextField") (main v "isEditable" :bool)
                                                             (string= placeholder (%text (main v "placeholderString" :pointer)))))))))
               (if f
                   (progn (main f "setStringValue:" :void (kiln-c:objc-string text)) (ok (format nil "typed ~a" text)))
                   (fail (format nil "no field ~a" placeholder)))))))

(defun %to-native-page ()
  "Steps: 'next' until the page with the app-grade stories."
  (loop repeat 9 append (list '(:tap "next") '(:wait 0.5))))

(setf (gethash "native" *suites*)
      (append
       (list '(:expect "storybook" 10) '(:expect "A plain label." 5))
       (%to-native-page)
       (list
        '(:expect "nalert" 5)
        ;; an alert with a field, its text there already
        '(:tap "nalert") '(:expect "answer: none")
        '(:tap "ask") '(:expect "Your name")
        '(:tap "OK") '(:expect "answer: 0 Ada")
        ;; a form, in a sheet: its fields' labels, its note; its button a :tap; each control's value as it closes
        '(:tap "form") '(:expect "form: none")
        '(:tap "edit") '(:expect "Host") '(:expect "A note under the form.")
        '(:tap "Check") '(:wait 0.5)
        '(:tap "Save") '(:expect "form: 1 example.org 443 1 1 checked")
        ;; the invoice: the amount, the QR code, Copy, Open in Wallet, the status line Lisp set
        '(:tap "invoice") '(:expect "invoice: none")
        '(:tap "pay") '(:expect "5,000 sats") '(:expect "Waiting for the storybook...")
        '(:expect "Open in Wallet") '(:expect "Copy")
        '(:tap "Done") '(:expect "invoice: closed")
        ;; Quick Look, in a sheet with Share and Done
        '(:tap "look") '(:expect "previewed: no")
        '(:tap "open note") '(:expect "Share…" 5)
        '(:tap "Done") '(:expect "previewed: yes")
        ;; an ordinary Mac app over the storybook
        '(:tap "app") '(:expect "app: none")
        '(:tap "open app") '(:expect "Story App" 5)
        '(:expect "Places") '(:expect "folders and a file")            ; a section's header, a row's subtitle
        '(:expect "Archive") '(:expect "120")                          ; a row's detail
        '(:select-row 1) '(:expect "app: row 0")                       ; Inbox: a screen pushed
        '(:expect "Back") '(:wait 1) '(:expect-not "Archive")
        '(:tap "Back") '(:expect "app: popped") '(:expect "Archive")
        (choose-in-menu-button "Menu" "Show Status") '(:expect "app: menu 2")
        '(:expect "Working   40%")                                     ; the status bar, along the bottom
        '(:tap "Cancel") '(:wait 0.5)
        (choose-in-row-menu 1 "Flag") '(:expect "app: action 1 0")     ; a row's action, from its right-click menu
        '(:select-row 5) '(:expect "No Messages" 5)                    ; Chat: an empty table's message
        '(:wait 1)
        '(:tap "Message") '(:type "hello") '(:wait 0.5))
       (list
        ;; the compose bar: whatever was typed (or, the window not being key, set as typing would), sent
        `(:call ,(lambda ()
                   (let ((f (first (%all-matching (lambda (v) (and (%kind-p v "NSTextField") (main v "isEditable" :bool)
                                                                   (string= "Message" (%text (main v "placeholderString" :pointer)))))))))
                     (when (and f (string/= "hello" (%text (main f "stringValue" :pointer))))
                       (format t "~&(typing did not reach the field: the window is not key; set instead)~%")
                       (main f "setStringValue:" :void (kiln-c:objc-string "hello"))))))
        '(:tap "Send") '(:expect "app: said hello") '(:expect "hello")
        '(:tap "Back") '(:wait 1)
        ;; the browser: its folders as columns under a bar that holds still, a file in its pane
        '(:select-row 4) '(:expect "notes.txt" 5) '(:expect "docs")
        '(:wait 1)
        '(:select-row 0) '(:expect "plan.md") '(:expect "app: docs")
        '(:tap "Back") '(:expect "app: up a folder") '(:expect-not "plan.md")
        '(:wait 0.5)
        '(:select-row 1) '(:expect "app: previewing") '(:wait 1)
        (expect-containing "A second line.")
        '(:tap "Close") '(:expect "app: shelf closed")
        '(:tap "Back") '(:expect "app: left the browser") '(:expect "Story App")
        '(:tap "xmark") '(:expect "app: closed")
        '(:expect-not "Story App" 3)
        ;; round to the first page
        '(:tap "next") '(:expect "A plain label." 5)
        '(:tap "close") '(:expect-not "storybook"))))

;;; ---- MAC_UI_SUITE=native-more: the calls the storybook's app does not reach, driven straight -----------------------
;;; A navigation container presented over the storybook, then: a placeholder and its button, rows ordered by a key,
;;; a README in Markdown, a result in the status bar and its OK, the count under rows still coming; a browser with its
;;; info lines, its options menu, its filter, a subtitle, and its pane's views -- a hex dump, an image, Markdown --
;;; and the view menu; then the pictures, files, the clock and the resolver.

(defvar *heard* '() "(kind handle value) each, newest first: what the native calls sent")
(defvar *n* (make-hash-table) "what the steps made: :nav :root :table :browser :page")

(defun %native (name &rest args) (apply (find-symbol name "KILN-NATIVE") args))
(defun %n (k) (gethash k *n*))
(defun listen (kind h) (kiln-swift:on-event kind h (lambda (v hh) (push (list kind hh v) *heard*))))

(defun heard (kind &optional (value nil value-p))
  "A step: KIND was sent (with VALUE, if given)."
  `(:call ,(lambda ()
             (if (find-if (lambda (e) (and (eq (first e) kind) (or (not value-p) (equal (third e) value)))) *heard*)
                 (ok (format nil "heard ~(~s~)~@[ ~s~]" kind value))
                 (fail (format nil "not heard: ~(~s~)~@[ ~s~] (heard ~s)" kind value (subseq *heard* 0 (min 4 (length *heard*)))))))))

(defun check (what fn)
  `(:call ,(lambda () (if (ignore-errors (funcall fn)) (ok what) (fail what)))))

(defun do-step (fn) `(:call ,fn))

(defun %write-file (path text)
  (with-open-file (o path :direction :output :if-exists :supersede) (write-string text o))
  path)

(defun %write-bytes (path n)
  (with-open-file (o path :direction :output :if-exists :supersede :element-type '(unsigned-byte 8))
    (dotimes (i n) (write-byte (mod i 256) o)))
  path)

(defun %post-text-change (placeholder text)
  "The search field whose placeholder is PLACEHOLDER given TEXT, and its delegate told, as typing does."
  (let ((f (first (%all-matching (lambda (v) (and (%kind-p v "NSSearchField")
                                                  (string= placeholder (%text (main v "placeholderString" :pointer)))))))))
    (when f
      (main f "setStringValue:" :void (kiln-c:objc-string text))
      (main (main (%cls "NSNotificationCenter") "defaultCenter" :pointer) "postNotificationName:object:" :void
            (kiln-c:c-variable "NSControlTextDidChangeNotification") f)
      t)))

(setf (gethash "native-more" *suites*)
      (list
       '(:expect "storybook" 10)
       (do-step (lambda ()
                  (let* ((nav (%native "APP-NAV-PRESENT" "More")) (root (%native "APP-NAV-ROOT" nav))
                         (table (%native "APP-TABLE" root)))
                    (setf (gethash :nav *n*) nav (gethash :root *n*) root (gethash :table *n*) table)
                    (listen :placeholder table) (listen :statuscancel nav) (listen :tap 0)
                    (%native "APP-TABLE-PLACEHOLDER" table :title "Nothing" :message "Here yet." :image "tray" :button "Load"))))
       '(:expect "More" 5) '(:expect "Nothing") '(:expect "Here yet.")
       '(:tap "Load") '(:wait 0.3) (heard :placeholder)
       (do-step (lambda ()
                  (let ((table (%n :table)))
                    (%native "APP-TABLE-PLACEHOLDER" table)
                    (%native "APP-TABLE-SET" table '((:title "small" :keys (:size 1) :sort "small" :section "Files")
                                                     (:title "big" :keys (:size 9) :sort "big" :section "Files" :bar 500)
                                                     (:title "mid" :keys (:size 5) :sort "mid" :section "Files"
                                                      :subtitle "a/b/c/d/e" :trim "c/d/e" :dot :gray :chevron t)))
                    (%native "APP-TABLE-ORDER" table :key :size :descending t))))
       '(:expect-not "Nothing") '(:expect "big") '(:expect "Files")
       (check "rows ordered by :size, descending: big, mid, small"
              (lambda () (let ((table (find-class "NSTableView")))
                           (flet ((title (row) (let ((cell (main table "viewAtColumn:row:makeIfNecessary:" :pointer 0 row 1)))
                                                 (some (lambda (v) (and (%kind-p v "NSTextField")
                                                                        (member (%text (main v "stringValue" :pointer)) '("big" "mid" "small") :test #'string=)
                                                                        (%text (main v "stringValue" :pointer))))
                                                       (let ((out '())) (labels ((w (v) (push v out) (mapc #'w (%subviews v)))) (w cell)) (nreverse out))))))
                             (equal (list (title 1) (title 2) (title 3)) '("big" "mid" "small"))))))
       (do-step (lambda () (%native "APP-TABLE-README" (%n :table) "README" (format nil "# Welcome~%~%Some *text* and `code`.~%~%- one~%- two") :markdown t)))
       '(:wait 0.5) (expect-containing "Welcome") (expect-containing "Some text and code.") '(:expect "README")
       (do-step (lambda () (%native "APP-TABLE-APPEND" (%n :table) '((:title "late" :section "Files")))
                  (%native "APP-TABLE-LOADING" (%n :table) t)))
       '(:wait 0.8) '(:expect "4 so far")
       (do-step (lambda () (%native "APP-TABLE-LOADING" (%n :table) nil) (%native "APP-TABLE-SCROLL-END" (%n :table) :animated t)))
       '(:wait 0.5) '(:expect-not "4 so far")
       (do-step (lambda () (%native "APP-STATUS" (%n :nav) "Copied — 3 files")))
       '(:expect "Copied   3 files") '(:expect "OK")
       '(:tap "OK") '(:expect-not "Copied   3 files")
       (do-step (lambda () (%native "APP-STATUS" (%n :nav) "Going" :cancel t)))
       '(:expect "Going") '(:tap "Cancel") '(:wait 0.3) (heard :statuscancel)
       (do-step (lambda () (%native "APP-STATUS" (%n :nav) "")))
       '(:expect-not "Going" 2)
       (do-step (lambda () (%native "APP-SET-TITLE" (%n :root) "Renamed")))
       '(:expect "Renamed")
       (do-step (lambda () (%native "APP-PATH-TITLE" (%n :root) '("home" "docs" "deep"))))
       '(:expect "home / docs / deep")
       ;; a browser: info, options, filter, subtitle; its pane
       (do-step (lambda ()
                  (let* ((b (%native "APP-BROWSER")) (page (%native "APP-BROWSER-PUSH" b '("srv" "root")))
                         (dir (%native "APP-DOCUMENTS")))
                    (setf (gethash :browser *n*) b (gethash :page *n*) page)
                    (dolist (k '(:options :info :hexmore :viewas :previewed :select :pop)) (listen k b) (listen k page))
                    (%native "APP-TABLE-SET" page '((:title "alpha.txt" :image "doc") (:title "beta.bin" :image "doc")
                                                    (:title "gamma.md" :image "doc") (:title "pic.jpg" :image "photo")))
                    (%native "APP-TABLE-INFO" page "4 files    [[externaldrive]] srv")
                    (%native "APP-TABLE-OPTIONS" page '((:id 7 :title "By Name" :on t :group 0 :header "Sort")
                                                        (:id 8 :title "By Size" :group 0)
                                                        (:id 9 :title "Hidden Files" :group 1)))
                    (%native "APP-BROWSER-SUBTITLE" b "a server")
                    (%write-bytes (format nil "~a/beta.bin" dir) 300)
                    (%write-file (format nil "~a/gamma.md" dir) (format nil "# Gamma~%~%A **bold** word."))
                    (%native "APP-SHOW" (%n :nav) b))))
       '(:expect "alpha.txt" 5) '(:expect "a server") (expect-containing "4 files")
       (choose-in-menu-button "Sort and View" "By Size") '(:wait 0.3) (heard :options 8)
       (do-step (lambda () (%post-text-change "Filter" "ta")))
       '(:wait 0.5) '(:expect "beta.bin") '(:expect-not "alpha.txt")
       (do-step (lambda () (%post-text-change "Filter" "zzz")))
       '(:expect "No Results")
       (do-step (lambda () (%post-text-change "Filter" "")))
       '(:expect "alpha.txt")
       (do-step (lambda () (let ((b (%n :browser)) (path (format nil "~a/beta.bin" (%native "APP-DOCUMENTS"))))
                             (%native "APP-BROWSER-HEX-TOTAL" b 300)
                             (%native "APP-BROWSER-PREVIEW" b path "beta.bin" :kind :hex)
                             (%native "APP-BROWSER-PREVIEW-VIEWS" b '(("Text" "doc.plaintext") ("Hex" "number")) 1))))
       '(:wait 0.8) (expect-containing "00000000  00 01 02 03") (expect-containing "00000120  20 21 22 23")
       '(:expect "beta.bin")
       (choose-in-menu-button "View As" "Text") '(:wait 0.3) (heard :viewas 0)
       (do-step (lambda () (%native "APP-BROWSER-PREVIEW" (%n :browser) (format nil "~a/gamma.md" (%native "APP-DOCUMENTS"))
                                    "gamma.md" :kind :markdown)))
       '(:wait 0.5) (expect-containing "A bold word.")
       (do-step (lambda ()
                  (let* ((icon "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericDocumentIcon.icns")
                         (out (format nil "~a/pic.jpg" (%native "APP-DOCUMENTS"))))
                    (multiple-value-bind (w h px) (%native "APP-THUMBNAIL" icon 64)
                      (setf (gethash :thumb *n*) (and w h px (list w h (length px)))))
                    (setf (gethash :jpeg *n*) (%native "APP-IMAGE-JPEG" icon 128 out))
                    (%native "APP-BROWSER-PREVIEW" (%n :browser) out "pic.jpg" :kind :image))))
       '(:wait 0.5)
       (check "app_thumbnail: a picture's pixels" (lambda () (let ((th (%n :thumb))) (and th (plusp (first th)) (= (third th) (* (first th) (second th)))))))
       (check "app_image_jpeg: a JPEG written" (lambda () (plusp (%n :jpeg))))
       (check "the image in the pane" (lambda () (let ((iv (find-class "NSImageView" 0)))
                                                   (and iv (some (lambda (v) (plusp (main v "image" :pointer)))
                                                                 (%all-matching (lambda (v) (%kind-p v "NSImageView"))))))))
       '(:tap "Close") '(:wait 0.3) (heard :previewed)
       ;; Command-[ is the Go menu's Back (its key AppKit matches): chosen, as the key does
       `(:call ,(lambda ()
                  (let* ((bar (main (main (%cls "NSApplication") "sharedApplication" :pointer) "mainMenu" :pointer))
                         (go (main bar "itemWithTitle:" :pointer (kiln-c:objc-string "Go")))
                         (menu (and (plusp go) (main go "submenu" :pointer))))
                    (if (and menu (plusp menu) (%perform-item menu "Back")) (ok "Go > Back (Command-[)") (fail "no Go > Back")))))
       '(:wait 1) '(:expect "home / docs / deep")
       ;; pictures, files, the clock, the resolver
       (check "app_documents: a folder" (lambda () (probe-file (%native "APP-DOCUMENTS"))))
       (check "app_file_stamp: size and time" (lambda () (multiple-value-bind (size mtime) (%native "APP-FILE-STAMP" (format nil "~a/beta.bin" (%native "APP-DOCUMENTS")))
                                                           (and (= size 300) (> mtime 1700000000)))))
       (check "app_set_mtime" (lambda () (let ((p (format nil "~a/beta.bin" (%native "APP-DOCUMENTS"))))
                                           (and (%native "APP-SET-MTIME" p 1000000000)
                                                (= 1000000000 (nth-value 1 (%native "APP-FILE-STAMP" p)))))))
       (check "app_utc_offset: within a day" (lambda () (< -50400 (%native "APP-UTC-OFFSET") 50400)))
       (check "app_copy: on the pasteboard" (lambda () (%native "APP-COPY" "copied by the suite")
                                              (let ((s (main (main (%cls "NSPasteboard") "generalPasteboard" :pointer) "stringForType:" :retained
                                                             (kiln-c:c-variable "NSPasteboardTypeString"))))
                                                (prog1 (string= "copied by the suite" (%text s)) (kiln-c:objc-release s)))))
       (do-step (lambda () (let ((h (%native "APP-RESOLVE" "localhost"))) (listen :resolved h))))
       '(:wait 1.5) (heard :resolved "127.0.0.1")
       (do-step (lambda () (%native "APP-NAV-DISMISS" (%n :nav))))
       '(:expect-not "home / docs / deep" 3)
       '(:tap "close") '(:expect-not "storybook")))
