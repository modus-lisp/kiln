#!/bin/bash
# kiln peas --each's scheduler (boot/pea-each.py) over a writer that only pretends: a pea starts
# after what it needs, its plan holds just those, and one that fails takes only what needs it.
HERE=$(cd "$(dirname "$0")" && pwd -P); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; cd "$T" || exit 1
python3 - <<'PY'
import json
g = {'a': [], 'b': ['a'], 'bad': ['a'], 'c': ['bad'], 'd': ['c', 'b'], 'e': ['b']}
json.dump([dict(name=n, deps=d, systems=[n], lisp='("%s")' % n) for n, d in g.items()], open('plan.json', 'w'))
PY
cat > writer <<'SH'
#!/bin/bash
d=$(dirname "$3"); n=$(basename "$d")
[[ $n == bad ]] && exit 3
[[ $n != e ]] || [[ $(tr -d '()"\n' < "$d/plan.lisp") == abe && -f $d/../../out/b.pea ]] || exit 4
echo pea > "$d/out/$n.pea"; echo "PEAS 1 made"
SH
chmod +x writer; mkdir w; : > w/run-head.k1.lisp; : > w/run-head.k2.lisp
python3 "$HERE/../boot/pea-each.py" plan.json w cache 4 "k1==$T/writer" "k2=env=$T/writer" > out.txt || { echo "  FAIL pea-each.py exited $?"; exit 1; }
got=$(cut -d' ' -f1-3 out.txt | sed 's/ *$//' | tr '\n' ';')
want='MADE a;MADE b;FAILED bad k1;FAILED bad k2;FAILED c k1;FAILED c k2;FAILED d k1;FAILED d k2;MADE e;'
if [[ $got == "$want" ]]; then echo "  ok   a failed pea takes only what needs it"; else echo "  FAIL got $got"; exit 1; fi
