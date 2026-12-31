"""bootstrap-stubs.py FILE... -- Lisp for a system that takes the desk's FILEs without the desk (kiln bootstrap): the
packages they name symbols of, each with those names in it and nothing behind them, and the desk's variables that
are looked at whether there is a desk or not.  What calls one of these functions is a window or the SSH server, and
runs only where there is one."""
import re, sys
PACKAGES = ('glass', 'glass.desk', 'conch')
names = {p: set() for p in PACKAGES}
for f in sys.argv[1:]:
    t = re.sub(r'"(?:\\.|[^"\\])*"', '""', open(f).read(), flags=re.S)
    for p, s in re.findall(r"(?<![\w.:*%-])([a-z.]+):(?!:)([^\s()'`,;]+)", re.sub(r';.*', '', t)):
        if p in names: names[p].add(s)
for p in PACKAGES:
    print('(defpackage #:%s (:use #:cl) (:export %s))' % (p, ' '.join('#:' + s for s in sorted(names[p]))))
print('''(in-package :cl-user)
(defvar *kiln-desk* nil)
(defvar *kiln-desk-size* (cons 0 0))
(defvar *kiln-desk-setup-hooks* nil)
(defvar *kiln-loop-errors* 0)''')
