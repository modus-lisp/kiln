"""t420-pod-plan.py MEMBERS WDIR SKIP... -- the plan of kiln t420 --peas's pod, as Lisp for
boot/t420-pea-write.lisp: the desk's members (MEMBERS, from t420-pod-members.py, which printed
them in order on stdin: NAME DEP,DEP) and then the --with libraries (WDIR/packages.json, its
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
def provider(dep):  # the pea that provides system DEP, or None (the image's own: sb-posix ...)
    r = repo(dep)
    return r if r in have or r in libs else None
libs = {}
for x in pk['order']:
    r = repo(x)
    if x in skip or r in skip or r in have:
        continue
    if r not in libs:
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
                sys.exit('t420-pod-plan: %s.tar has no %s/' % (x, r))
        libs[r] = [r, d, [], []]
        plan.append(libs[r])
    libs[r][3].append(x)
    for dep in pk['systems'][x].get('depends_on') or []:
        p = provider(dep)
        if p and p != r and p not in libs[r][2]:
            libs[r][2].append(p)

def files(d):
    out = []
    for base, dirs, fs in os.walk(d):
        dirs[:] = sorted(x for x in dirs if not x.startswith('.'))
        for f in sorted(fs):
            if not f.startswith('.'):
                out.append(os.path.relpath(os.path.join(base, f), d))
    return sorted(out)

def q(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'
print('(')
for name, d, deps, systems in plan:
    print(' (%s %s (%s) (%s)\n  (%s))' % (q(name), q(os.path.abspath(d) + '/'), ' '.join(map(q, deps)),
                                         ' '.join(map(q, systems)), ' '.join(map(q, files(d)))))
print(')')
