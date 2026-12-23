"""pea-plan.py MEMBERS WDIR SKIP... -- the plan of a pod's peas, as Lisp for boot/pea-write.lisp
(kiln t420 --peas, kiln peas): first the members on stdin, in order, NAME DEP,DEP (the desk's,
from t420-pod-members.py; kiln peas gives bordeaux-threads alone, or nothing), each in MEMBERS/NAME;
then the libraries (WDIR/packages.json, its
tarballs unpacked under MEMBERS).  A library is one pea per repository: the systems of one
tarball (natrium/gossamer and natrium) go in one pea, where the first of them falls in the
order.  SKIP: libraries the desk carries as members already (and bordeaux-threads, which the
image has).  Prints the plan: ((NAME DIR (DEP ...) (SYSTEM ...) (FILE ...)) ...)."""
import json, os, subprocess, sys

members, wdir = sys.argv[1:3]
skip = set(sys.argv[3:])
plan = []  # [name, dir, deps, systems]
for line in sys.stdin:
    if line.strip():
        name, _, deps = line.split()[0], None, (line.split() + [''])[1]
        plan.append([name, os.path.join(members, name), [d for d in deps.split(',') if d], [name]])
have = {p[0] for p in plan}

pk = json.load(open(os.path.join(wdir, 'packages.json')))
def repo(x):
    return x.split('/')[0]
# A repository's systems go in one pea while the order allows: a system joins its repo's latest
# pea only if everything it depends on is in that pea or an earlier one.  Else it starts another
# pea of the same repository (NAME+2 ...): cl-transport/ice needs seal, which needs
# cl-transport/sockets, so cl-transport is two peas with seal between them.
libs = {}       # pea name -> [name, dir, deps, systems]
where = {}      # system -> pea name
latest = {}     # repo -> its latest pea's name
pos = {p[0]: i for i, p in enumerate(plan)}
# ALIASES (KILN_PEA_ALIASES="glass-term=glass/term"): another name libraries ask for a system by.
# The writer has the same alias; here it puts the system's pea among the ones its user depends on.
alias = dict(p.split('=', 1) for p in os.environ.get('KILN_PEA_ALIASES', '').split() if '=' in p)
# NEEDS an .asd does not show, SYSTEM -> systems (those in the plan before it count).  Installed in
# the plan's order they are there anyway; a pea made or fetched with only what it names is not.
NEEDS = {
    # its .asd calls QUICK-DEFSYSTEM, a macro of its own, with :deps
    'queues.simple-cqueue': ['queues', 'bordeaux-threads'],
    # its gray.lisp asks the backend for a name at read time, and Modus's backend is modus-swank's
    'micros': ['modus-swank/micros-prelude'],
    # async-process and dexador are C through CFFI; on Modus they are glass-apps' stand-ins
    'lem-process': ['glass-apps/lem-lisp-stand-ins'],
    'lem-lisp-mode': ['glass-apps/lem-lisp-stand-ins'],
}
def needs(x):
    return (pk['systems'][x].get('depends_on') or []) + NEEDS.get(x, [])
def provider(dep):  # the pea that provides system DEP, or None (the image's own: sb-posix ...)
    dep = alias.get(dep, dep)
    if dep in where:
        return where[dep]
    r = repo(dep)
    return r if r in have else latest.get(r)
# SUBSTITUTES (KILN_POD_AS="glass/nostr=t420-glass-nostr ..."): a system the board supplies its own
# version of, in WDIR/SUBSTITUTE/; its pea stands where the system falls in the order, and the
# writer resolves the name to it (an ASDF alias)
subst = dict(p.split('=', 1) for p in os.environ.get('KILN_POD_AS', '').split() if '=' in p)
for x in pk['order']:
    if x in subst:
        s_ = subst[x]
        if s_ not in libs:
            deps = [p for p in (provider(d) for d in (pk['systems'][x].get('depends_on') or [])) if p]
            libs[s_] = [s_, os.path.join(wdir, s_), deps, [s_]]
            pos[s_] = len(plan)
            plan.append(libs[s_])
        where[x] = s_
        continue
    r = repo(x)
    if x in skip or r in skip or r in have:
        continue
    deps = [p for p in (provider(d) for d in needs(x)) if p]
    cur = latest.get(r)
    if cur is not None and any(pos[p] > pos[cur] for p in deps if p != cur):
        cur = None
    if cur is None:
        d = os.path.join(members, r)
        if not os.path.isdir(d):
            os.makedirs(members, exist_ok=True)
            tar = os.path.join(wdir, pk['systems'][x]['tar'])
            subprocess.run(['tar', 'xf', tar, '-C', members], check=True)
            # a third-party tarball names its folder by release (cl-base64-20201016-git/)
            if not os.path.isdir(d):
                names = subprocess.run(['tar', 'tf', tar], check=True, capture_output=True, text=True).stdout.split()
                tops = {n.split('/')[0] for n in names if n.split('/')[0]}
                if len(tops) == 1:
                    top = os.path.join(members, tops.pop())
                    if os.path.isdir(top):
                        os.rename(top, d)
            if not os.path.isdir(d):
                sys.exit('pea-plan: %s.tar has no %s/' % (x, r))
        n = sum(1 for p in libs.values() if repo(p[0].split('+')[0]) == r)
        cur = r if n == 0 else '%s+%d' % (r, n + 1)
        libs[cur] = [cur, d, ([latest[r]] if r in latest else []), []]
        pos[cur] = len(plan)
        plan.append(libs[cur])
        latest[r] = cur
    libs[cur][3].append(x)
    where[x] = cur
    for p in deps:
        if p != cur and p not in libs[cur][2]:
            libs[cur][2].append(p)

# THE BOARD'S OWN SYSTEMS (KILN_POD_LAST="t420-apps t420-gateway"): ones kiln t420 puts together
# in WDIR/NAME/ (the apps over the libraries, the gateway with its socket layer).  Their .asd
# names no dependencies -- they come after everything and use what is loaded -- so each is a
# pea of its own, last, in that order, built against every pea before it.
for s_ in os.environ.get('KILN_POD_LAST', '').split():
    d = os.path.join(wdir, s_)
    if not os.path.isfile(os.path.join(d, s_ + '.asd')):
        sys.exit('pea-plan: no %s/%s.asd' % (wdir, s_))
    plan.append([s_, d, [p[0] for p in plan], [s_]])

# A pea's source layer: the repository's folder without its tests, tools and demos (weft's
# inspect/ alone is 9 MB, and weft is three peas: the guest unpacked 13 MB per pea and ran out of
# heap).  A system that loads a file from one of these fails in the writer, saying which.
NOT_SOURCE = {'inspect', 'test', 'tests', 't', 'bench', 'benchmarks', 'demo', 'demos', 'docs', 'doc',
              'tools', 'bin', 'examples', 'scripts'}

def files(d):
    out = []
    for base, dirs, fs in os.walk(d):
        top = os.path.abspath(base) == os.path.abspath(d)
        dirs[:] = sorted(x for x in dirs if not x.startswith('.') and not (top and x in NOT_SOURCE))
        for f in sorted(fs):
            if not f.startswith('.'):
                out.append(os.path.relpath(os.path.join(base, f), d))
    return sorted(out)

def q(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'
def lisp(name, d, deps, systems):
    return ' (%s %s (%s) (%s)\n  (%s))' % (q(name), q(os.path.abspath(d) + '/'), ' '.join(map(q, deps)),
                                          ' '.join(map(q, systems)), ' '.join(map(q, files(d))))
print('(')
for p in plan:
    print(lisp(*p))
print(')')
# the same for boot/pea-each.py, which gives each pea's writer its part of the plan
if os.environ.get('KILN_PEA_PLAN_JSON'):
    with open(os.environ['KILN_PEA_PLAN_JSON'], 'w') as f:
        json.dump([dict(name=p[0], deps=p[2], systems=p[3], lisp=lisp(*p)) for p in plan], f)
