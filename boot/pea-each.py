"""pea-each.py PLAN.json WORK CACHE JOBS KIND=PREFIX=WRITER ... -- kiln peas --each: make each pea of
one plan in a writer of its own, up to JOBS at once.

A pea starts when every pea it needs is made: its writer runs boot/pea-write.lisp on the pea and
what it needs, which are all in the cache by then, so it compiles that one pea and nothing is
compiled twice.  One that fails takes only the peas that need it.  WORK/run-head.KIND.lisp is what
a writer loads first (lib/pea.lisp, the aliases); its peas come out in WORK/KIND/out/NAME.pea.

Prints MADE NAME for a pea every kind made and FAILED NAME KIND WHY for the others."""
import json, os, shlex, shutil, subprocess, sys
from concurrent.futures import FIRST_COMPLETED, ThreadPoolExecutor, wait

plan_file, work, cache, jobs = sys.argv[1:5]
kinds = [k.split('=', 2) for k in sys.argv[5:]]
plan = json.load(open(plan_file))
by = {p['name']: p for p in plan}
boot = os.path.dirname(os.path.abspath(__file__))

def closure(name):
    seen, todo = set(), [name]
    while todo:
        n = todo.pop()
        if n not in seen:
            seen.add(n)
            todo += by[n]['deps']
    return seen

def make(kind, prefix, writer, name):
    """Run the writer for NAME; None, or why it failed."""
    d = os.path.join(work, kind, 'each', name)
    out = os.path.join(d, 'out', '')
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(out)
    need = closure(name)
    with open(os.path.join(d, 'plan.lisp'), 'w') as f:
        f.write('(\n%s\n)\n' % '\n'.join(p['lisp'] for p in plan if p['name'] in need))
    with open(os.path.join(d, 'run.lisp'), 'w') as f:
        f.write(open(os.path.join(work, 'run-head.%s.lisp' % kind)).read())
        f.write('(defvar *plan* (with-open-file (s "%s/plan.lisp") (read s)))\n' % d)
        f.write('(defvar *cache* "%s/%s/")\n(defvar *pod* nil)\n(defvar *out* "%s")\n' % (cache, kind, out))
        f.write('(load "%s/pea-write.lisp")\n' % boot)
    env = dict(os.environ, MODUS_FASL_DIR=d + '/fasl', MODUS_PEA_DIR=d + '/unpack')
    log = os.path.join(work, kind, 'log', name + '.log')
    with open(log, 'w') as f:
        code = subprocess.run(shlex.split(prefix) + [writer, '--non-interactive', '--load', d + '/run.lisp'],
                              stdin=subprocess.DEVNULL, stdout=f, stderr=subprocess.STDOUT, env=env).returncode
    pea = out + name + '.pea'
    done = any(l.startswith(b'PEAS ') for l in open(log, 'rb'))
    if code == 0 and done and os.path.exists(pea):
        os.replace(pea, os.path.join(work, kind, 'out', name + '.pea'))
        why = None
    else:
        why = 'exit %d, see %s' % (code, log)
    shutil.rmtree(d, ignore_errors=True)
    return why

for kind, _, _ in kinds:
    for s in ('out', 'log'):
        os.makedirs(os.path.join(work, kind, s), exist_ok=True)
    os.makedirs(os.path.join(cache, kind), exist_ok=True)

state = {}     # (kind, name) -> True made, or why not
left = [(k, p['name']) for k, _, _ in kinds for p in plan]
how = {k: (prefix, writer) for k, prefix, writer in kinds}
running = {}
with ThreadPoolExecutor(int(jobs)) as pool:
    while left or running:
        later = []
        for k, n in left:
            deps = [(state.get((k, d)), d) for d in by[n]['deps']]
            bad = [d for s, d in deps if isinstance(s, str)]
            if bad:
                state[k, n] = 'needs %s' % bad[0]
            elif all(s is True for s, d in deps):
                running[pool.submit(make, k, how[k][0], how[k][1], n)] = (k, n)
            else:
                later.append((k, n))
        progressed = len(later) < len(left)
        left = later
        if running:
            for f in wait(running, return_when=FIRST_COMPLETED).done:
                key = running.pop(f)
                state[key] = f.result() or True
        elif left and not progressed:
            sys.exit('pea-each: a cycle among ' + ', '.join(sorted({n for _, n in left})))
for p in plan:
    bad = [(k, state[k, p['name']]) for k, _, _ in kinds if state[k, p['name']] is not True]
    if bad:
        for k, why in bad:
            print('FAILED %s %s %s' % (p['name'], k, why))
    else:
        print('MADE %s' % p['name'])
