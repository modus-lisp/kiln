#!/usr/bin/env bash
# pea-merge-test.sh -- boot/pea-merge.lisp keeps everything the writers wrote: every entry of
# every layer, those beside the library's files (.packed/, the functions a record leaves packed)
# included.  Peas merged without them load nowhere.
set -uo pipefail
HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd); ROOT=$(cd -- "$HERE/.." && pwd)
LIB=$ROOT/../modus/lib/pea.lisp; [ -n "${KILN_MODUS:-}" ] && LIB=$KILN_MODUS/lib/pea.lisp
[ -f "$LIB" ] || { echo '  skip no modus checkout beside kiln'; exit 0; }
command -v sbcl >/dev/null || { echo '  skip no sbcl on PATH'; exit 0; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/w32" "$T/w64" "$T/out"
cat > "$T/run.lisp" <<EOF
(load "$LIB")
(defun o (s) (%pea-octets-of-string s))
(defun entries (file) (pea-entries (pea-read file)))
(defun writer (dir root)
  (%pea-write-file (concatenate 'string dir "lib.pea")
    (pea-build :name "lib" :systems '((:name "lib" :asd "lib.asd"))
      :layers (list (list (list :kind :source) (cons "lib.asd" (o "asd")) (cons "src/a.lisp" (o "(defun a ())")))
                    (list (list :kind :bytecode :format "mvm" :root root :class root)
                          (cons "src/a.lisp" (o (concatenate 'string root "record")))
                          (cons ".packed/src/a.lisp" (o (concatenate 'string root "functions"))))))))
(writer "$T/w32/" "mvm/w32/") (writer "$T/w64/" "mvm/w64/")
(defvar *names* '("lib")) (defvar *dirs* '("$T/w32/" "$T/w64/")) (defvar *out* "$T/out/")
(defvar *pod* nil) (defvar *roots* nil) (defvar *aliases* nil)
(load "$ROOT/boot/pea-merge.lisp")
(let ((got (entries "$T/out/lib.pea")) (bad 0))
  (dolist (w '("$T/w32/lib.pea" "$T/w64/lib.pea"))
    (dolist (e (entries w))
      (unless (or (string= (car e) "manifest") (equalp (cdr e) (cdr (assoc (car e) got :test #'string=))))
        (incf bad) (format t "~&LOST ~a~%" (car e)))))
  (format t "~&~:[LOSES ~d~;WHOLE~]~%" (zerop bad) bad))
EOF
out=$(sbcl --script "$T/run.lisp" 2>&1)
if grep -q '^WHOLE' <<< "$out"; then echo '  ok   a merged pea has every entry of every layer, packed functions included'
else echo '  FAIL merged peas lose entries:'; tail -5 <<< "$out" | sed 's/^/       /'; exit 1; fi
