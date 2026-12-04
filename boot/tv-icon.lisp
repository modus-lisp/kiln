":" ; exec "${LISP:-sbcl}" --dynamic-space-size 4096 --script "$0" "$@"
;;;; tv-icon.lisp ICON.png OUT.xcassets -- an Apple TV's icon and Top Shelf, made from an app's square icon.
;;;;
;;;; A TV's icon is a stack of layers that the system tilts against each other under the remote's thumb (the
;;;; parallax), in a "brand assets" set beside the Top Shelf's banners.  From one square picture: the BACK layer is
;;;; the picture blown up past the edges and blurred, a field of its own colours; the FRONT is the picture itself,
;;;; its corners rounded as iOS rounds them, with a soft shadow, on clear.  The Top Shelf banners are the two
;;;; flattened, the picture smaller.  bin/kiln runs it for a TV's build, and vessel's host/ios/build-ios.sh compiles
;;;; the catalog (MODUS_IOS_TV_ASSETS).  The pictures are pigment's PNGs; the drawing is here.

(require :asdf)
(let ((ql (merge-pathnames "quicklisp/setup.lisp" (user-homedir-pathname))))
  (when (probe-file ql) (load ql)))
(defvar *root* (let ((r (uiop:getenv "KILN_ROOT")))
                 (if (and r (plusp (length r)))
                     (uiop:ensure-directory-pathname r)
                     (uiop:pathname-parent-directory-pathname
                      (uiop:pathname-directory-pathname (uiop:pathname-parent-directory-pathname *load-truename*))))))
(asdf:initialize-source-registry
 `(:source-registry (:tree ,*root*) (:exclude "vendor" "deps" ".claude" ".git") :inherit-configuration))
(handler-bind ((warning #'muffle-warning))
  (let ((*standard-output* (make-broadcast-stream)))
    (asdf:load-system :pigment)))

(defpackage :kiln-tv-icon (:use :cl))
(in-package :kiln-tv-icon)

(deftype fvec () '(simple-array single-float (*)))

;;; A PICTURE is W x H, premultiplied RGBA in single floats from 0 to 1.
(defstruct (pic (:constructor %pic (w h px))) (w 0 :type fixnum) (h 0 :type fixnum) (px nil :type fvec))
(defun make-pic (w h) (%pic w h (make-array (* w h 4) :element-type 'single-float :initial-element 0f0)))

(defun read-icon (path)
  (let* ((img (or (pigment:png-decode (read-octets path)) (error "tv-icon: ~A is not a PNG" path)))
         (w (pigment:img-w img)) (h (pigment:img-h img)) (rgba (pigment:img-rgba img)) (p (make-pic w h))
         (px (pic-px p)))
    (dotimes (i (* w h) p)
      (let ((a (/ (aref rgba (+ (* i 4) 3)) 255f0)))
        (dotimes (c 3) (setf (aref px (+ (* i 4) c)) (* a (/ (aref rgba (+ (* i 4) c)) 255f0))))
        (setf (aref px (+ (* i 4) 3)) a)))))

(defun read-octets (path)
  (with-open-file (in path :element-type '(unsigned-byte 8))
    (let ((b (make-array (file-length in) :element-type '(unsigned-byte 8)))) (read-sequence b in) b)))

(defun halve (p)
  "P at half its size, each pixel the mean of four: so a picture drawn much smaller does not shimmer."
  (let* ((w (max 1 (floor (pic-w p) 2))) (h (max 1 (floor (pic-h p) 2))) (q (make-pic w h))
         (sw (pic-w p)) (sh (pic-h p)) (s (pic-px p)) (d (pic-px q)))
    (declare (fvec s d) (fixnum w h sw sh))
    (dotimes (y h q)
      (dotimes (x w)
        (dotimes (c 4)
          (flet ((at (xx yy) (aref s (+ (* (+ (* (min yy (1- sh)) sw) (min xx (1- sw))) 4) c))))
            (setf (aref d (+ (* (+ (* y w) x) 4) c))
                  (* 0.25f0 (+ (at (* 2 x) (* 2 y)) (at (1+ (* 2 x)) (* 2 y))
                               (at (* 2 x) (1+ (* 2 y))) (at (1+ (* 2 x)) (1+ (* 2 y))))))))))))

(defun for-size (p side)
  "P halved until it is no more than twice SIDE across."
  (loop while (> (pic-w p) (* 2 side)) do (setf p (halve p)))
  p)

(defun sample (p x y out)
  "P at (X, Y), in its pixels (centres at +0.5), bilinear and clamped to its edges, into OUT (4 floats)."
  (declare (type single-float x y) (type (simple-array single-float (4)) out))
  (let* ((w (pic-w p)) (h (pic-h p)) (px (pic-px p))
         (fx (- x 0.5f0)) (fy (- y 0.5f0))
         (x0 (floor fx)) (y0 (floor fy)) (tx (- fx x0)) (ty (- fy y0))
         (xa (max 0 (min (1- w) x0))) (xb (max 0 (min (1- w) (1+ x0))))
         (ya (max 0 (min (1- h) y0))) (yb (max 0 (min (1- h) (1+ y0)))))
    (declare (fvec px) (fixnum w h))
    (dotimes (c 4 out)
      (flet ((at (xx yy) (aref px (+ (* (+ (* yy w) xx) 4) c))))
        (setf (aref out c) (+ (* (- 1 ty) (+ (* (- 1 tx) (at xa ya)) (* tx (at xb ya))))
                              (* ty (+ (* (- 1 tx) (at xa yb)) (* tx (at xb yb))))))))))

(defun box-blur-1 (src dst w h stride channels radius horizontal)
  "One box pass of RADIUS along rows (HORIZONTAL) or columns, edges clamped: a sliding sum, so any radius costs
   the same."
  (declare (fvec src dst) (fixnum w h stride channels radius))
  (let ((n (if horizontal w h)) (lines (if horizontal h w)) (k (/ 1f0 (1+ (* 2 radius)))))
    (declare (fixnum n lines))
    (dotimes (line lines)
      (dotimes (c channels)
        (flet ((idx (i) (let ((i (max 0 (min (1- n) i))))
                          (+ c (* channels (if horizontal (+ (* line stride) i) (+ (* i stride) line)))))))
          (let ((sum 0f0))
            (declare (single-float sum))
            (loop for i from (- radius) to radius do (incf sum (aref src (idx i))))
            (dotimes (i n)
              (setf (aref dst (idx i)) (* sum k))
              (incf sum (- (aref src (idx (+ i radius 1))) (aref src (idx (- i radius))))))))))))

(defun blur (px w h channels sigma)
  "PX (W x H, CHANNELS floats a pixel) blurred in place, near enough a Gaussian of SIGMA: three box passes each way."
  ;; three boxes of 2r+1 each way have a variance of r(r+1), which is SIGMA^2
  (let ((r (max 1 (round (/ (- (sqrt (+ 1 (* 4 sigma sigma))) 1) 2))))
        (tmp (make-array (length px) :element-type 'single-float)))
    (dotimes (pass 3 px)
      (declare (ignorable pass))
      (box-blur-1 px tmp w h w channels r t)
      (box-blur-1 tmp px w h w channels r nil))))

(defun back (icon w h)
  "The icon scaled to cover W x H (and a margin, so the blur has no dark rim), blurred, a little darker and more
   saturated.  Made small and scaled up: a blur this wide (a tenth of the picture) leaves no detail to lose."
  (let* ((k (max 1 (ceiling (max w h) 320))) (sw (ceiling w k)) (sh (ceiling h k))
         (side (* 1.3f0 (max sw sh))) (s (/ side (pic-w icon)))
         (ox (/ (- sw side) 2)) (oy (/ (- sh side) 2))
         (small (make-pic sw sh)) (sp (pic-px small)) (v (make-array 4 :element-type 'single-float))
         (src (for-size icon (ceiling side))))
    (setf s (/ side (pic-w src)))
    (dotimes (y sh)
      (dotimes (x sw)
        (sample src (/ (- (+ x 0.5f0) ox) s) (/ (- (+ y 0.5f0) oy) s) v)
        (replace sp v :start1 (* (+ (* y sw) x) 4))))
    (blur sp sw sh 4 (/ (max sw sh) 10f0))
    (let ((out (make-pic w h)) (fk (float k 1f0)))
      (dotimes (y h out)
        (dotimes (x w)
          (sample small (/ (+ x 0.5f0) fk) (/ (+ y 0.5f0) fk) v)
          (let* ((a (max 1f-6 (aref v 3)))
                 (r (/ (aref v 0) a)) (g (/ (aref v 1) a)) (b (/ (aref v 2) a))
                 (l (+ (* 0.2126f0 r) (* 0.7152f0 g) (* 0.0722f0 b))))
            ;; CIColorControls: brightness -0.12, saturation 1.1; the back is opaque
            (flet ((adj (c) (max 0f0 (min 1f0 (- (+ l (* 1.1f0 (- c l))) 0.12f0)))))
              (let ((i (* (+ (* y w) x) 4)))
                (setf (aref (pic-px out) i) (adj r) (aref (pic-px out) (+ i 1)) (adj g)
                      (aref (pic-px out) (+ i 2)) (adj b) (aref (pic-px out) (+ i 3)) 1f0)))))))))

(defun rounded-coverage (x y cx cy half radius)
  "How much of the pixel at (X, Y) a rounded square covers (centre CX, CY; HALF its half side; RADIUS its corners'):
   a signed distance, antialiased over a pixel."
  (let* ((qx (- (abs (- x cx)) (- half radius))) (qy (- (abs (- y cy)) (- half radius)))
         (d (+ (- (sqrt (+ (expt (max qx 0) 2) (expt (max qy 0) 2))) radius) (min (max qx qy) 0))))
    (max 0f0 (min 1f0 (- 0.5f0 d)))))

(defun draw-icon (pic icon side)
  "ICON, SIDE pixels square with its corners rounded (iOS's 22.37%), at the middle of PIC, over a soft shadow below
   it (black at 45%, a fortieth of the side down, blurred a fifteenth), as the Swift version drew it."
  (let* ((w (pic-w pic)) (h (pic-h pic)) (px (pic-px pic))
         (cx (/ w 2f0)) (cy (/ h 2f0)) (half (/ side 2f0)) (radius (* side 0.2237f0))
         (shadow (make-array (* w h) :element-type 'single-float :initial-element 0f0))
         (dy (/ side 40f0)) (src (for-size icon (ceiling side))) (s (/ side (pic-w src)))
         (v (make-array 4 :element-type 'single-float)))
    (dotimes (y h)
      (dotimes (x w)
        (setf (aref shadow (+ (* y w) x)) (rounded-coverage (+ x 0.5f0) (+ y 0.5f0) cx (+ cy dy) half radius))))
    (blur shadow w h 1 (/ side 30f0))
    (dotimes (y h pic)
      (dotimes (x w)
        (let* ((i (* (+ (* y w) x) 4))
               (sa (* 0.45f0 (aref shadow (+ (* y w) x))))
               (cov (rounded-coverage (+ x 0.5f0) (+ y 0.5f0) cx cy half radius)))
          ;; the shadow over what is there, then the picture over both (premultiplied "over")
          (dotimes (c 4) (setf (aref px (+ i c)) (* (aref px (+ i c)) (- 1 sa))))
          (incf (aref px (+ i 3)) sa)
          (when (plusp cov)
            (sample src (/ (- (+ x 0.5f0) (- cx half)) s) (/ (- (+ y 0.5f0) (- cy half)) s) v)
            (let ((a (* cov (aref v 3))))
              (dotimes (c 4)
                (setf (aref px (+ i c)) (+ (* cov (aref v c)) (* (aref px (+ i c)) (- 1 a))))))))))))

(defun front (icon w h) (draw-icon (make-pic w h) icon (* h 0.78f0)))
(defun shelf (icon w h) (draw-icon (back icon w h) icon (* h 0.6f0)))

(defun write-pic (pic path opaque)
  "PIC as a PNG at PATH: straight alpha, or (OPAQUE: the back and the banners, as the TV wants them) none."
  (let* ((w (pic-w pic)) (h (pic-h pic)) (px (pic-px pic))
         (rgba (make-array (* w h 4) :element-type '(unsigned-byte 8))))
    (dotimes (i (* w h))
      (let ((a (aref px (+ (* i 4) 3))))
        (dotimes (c 3)
          (setf (aref rgba (+ (* i 4) c))
                (round (* 255 (max 0f0 (min 1f0 (if (or opaque (<= a 0f0)) (aref px (+ (* i 4) c))
                                                      (/ (aref px (+ (* i 4) c)) a))))))))
        (setf (aref rgba (+ (* i 4) 3)) (if opaque 255 (round (* 255 (max 0f0 (min 1f0 a))))))))
    (with-open-file (out path :direction :output :element-type '(unsigned-byte 8) :if-exists :supersede)
      (write-sequence (pigment:png-encode rgba w h :alpha (not opaque)) out))))

;;; THE CATALOG: Contents.json in each folder, as Xcode writes them.
(defun json (value)
  (with-output-to-string (s)
    (labels ((w (v)
               (cond ((stringp v) (format s "~S" v))
                     ((integerp v) (format s "~D" v))
                     ((and (consp v) (keywordp (car v)))       ; (:obj k v k v ...)
                      (format s "{")
                      (loop for (k x) on (cdr v) by #'cddr for first = t then nil
                            do (unless first (format s ","))
                               (format s "~S:" k) (w x))
                      (format s "}"))
                     (t (format s "[")
                        (loop for x in v for first = t then nil do (unless first (format s ",")) (w x))
                        (format s "]")))))
      (w value))))

(defvar *info* '(:obj "author" "xcode" "version" 1))

(defun contents (dir value)
  (ensure-directories-exist dir)
  (with-open-file (out (merge-pathnames "Contents.json" dir) :direction :output :if-exists :supersede)
    (write-string (json value) out)))

(defun sub (dir name) (uiop:ensure-directory-pathname (merge-pathnames name dir)))

(defun imageset (dir w h scales opaque make)
  "An image set of W x H points at SCALES, each picture made by MAKE (width, height in pixels)."
  (contents dir (list :obj "images" (loop for s in scales
                                          collect (list :obj "filename" (format nil "image@~Dx.png" s)
                                                        "idiom" "tv" "scale" (format nil "~Dx" s)))
                      "info" *info*))
  (dolist (s scales)
    (write-pic (funcall make (* w s) (* h s)) (merge-pathnames (format nil "image@~Dx.png" s) dir) opaque)))

(defun stack (brand icon name w h scales)
  (let ((dir (sub brand (format nil "~A.imagestack" name))))
    (contents dir (list :obj "layers" (list (list :obj "filename" "Front.imagestacklayer")
                                            (list :obj "filename" "Back.imagestacklayer"))
                        "info" *info*))
    (loop for (layer opaque make) in (list (list "Front" nil (lambda (w h) (front icon w h)))
                                           (list "Back" t (lambda (w h) (back icon w h))))
          do (let ((l (sub dir (format nil "~A.imagestacklayer" layer))))
               (contents l (list :obj "info" *info*))
               (imageset (sub l "Content.imageset") w h scales opaque make)))))

(defun main (args)
  (unless (= (length args) 2)
    (format *error-output* "usage: tv-icon ICON.png OUT.xcassets~%") (return-from main 2))
  (let* ((icon (read-icon (first args)))
         (out (uiop:ensure-directory-pathname (second args)))
         (brand (sub out "App Icon & Top Shelf Image.brandassets")))
    (contents out (list :obj "info" *info*))
    (contents brand
              (list :obj "assets"
                    (list (list :obj "filename" "App Icon - App Store.imagestack" "idiom" "tv"
                                "role" "primary-app-icon" "size" "1280x768")
                          (list :obj "filename" "App Icon.imagestack" "idiom" "tv"
                                "role" "primary-app-icon" "size" "400x240")
                          (list :obj "filename" "Top Shelf Image Wide.imageset" "idiom" "tv"
                                "role" "top-shelf-image-wide" "size" "2320x720")
                          (list :obj "filename" "Top Shelf Image.imageset" "idiom" "tv"
                                "role" "top-shelf-image" "size" "1920x720"))
                    "info" *info*))
    (stack brand icon "App Icon" 400 240 '(1 2))
    (stack brand icon "App Icon - App Store" 1280 768 '(1))
    (imageset (sub brand "Top Shelf Image.imageset") 1920 720 '(1 2) t (lambda (w h) (shelf icon w h)))
    (imageset (sub brand "Top Shelf Image Wide.imageset") 2320 720 '(1 2) t (lambda (w h) (shelf icon w h)))
    0))

(uiop:quit (main (uiop:command-line-arguments)))
