"""t420-pod-members.py SYS OUT -- split kiln t420's desk system (SYS: t420-desk/ with its .asd and
src/) into one ASDF system per library -- the members of the desk's pod (kiln t420 --peas).

Each member is a directory OUT/NAME with NAME.asd (its :depends-on) and its files under src/,
in the desk's load order.  Every desk file must belong to exactly one member.  A file this table
does not name goes to the last member, t420-desk, when it loads after every other member's files
(zero-rfbs did: t420-desk installs last, in the desk's order, so nothing changes for it); one
anywhere else stops the build, to be placed here, not silently dropped.
The order in the desk's .asd is kept within each member (vessel's files override one another:
t420-gpu after app), and between members the pod installs dependencies first.
Prints the members in install order: NAME DEP,DEP,..."""
import os, re, shutil, sys

sys_dir, out = sys.argv[1:3]
asd = open(os.path.join(sys_dir, 't420-desk.asd')).read()

# the desk's scribe/ module holds the scribe files; the rest are prefixed by library
order = []
m = re.search(r'\(:module "scribe" :serial t\s*:components \((.*?)\)\)\)', asd, re.S)
scribe = re.findall(r'\(:file "([^"]+)"\)', m.group(1) + ')') if m else []
for f in re.findall(r'\(:file "([^"]+)"\)', asd):
    order.append('scribe/' + f if f in scribe and not os.path.exists(os.path.join(sys_dir, 'src', f + '.lisp')) else f)

BOARD = ('desk-base', 't420', 't420-usb', 't420-usb-disk', 't420-data', 't420-usb-audio', 't420-wifi', 't420-entropy')
DESK = ('t420-gpu', 't420-video', 't420-video-mpeg2', 't420-video-vc1', 'zero-term',
        't420-settings', 't420-shares', 't420-files', 'memory-app', 't420-net', 't420-desk', 't420-x64')
MEMBERS = [  # name, dependencies, which desk files
    ('brotli-pure', [], lambda f: f.startswith('brotli-')),
    ('cram', [], lambda f: f.startswith('cram-')),
    ('scribe', ['brotli-pure', 'cram'], lambda f: f.startswith('scribe/')),
    ('glass', ['scribe'], lambda f: f.startswith('glass-') and not f.startswith(('glass-wm-', 'glass-term'))),
    ('glass-wm', ['glass'], lambda f: f.startswith('glass-wm-')),
    ('t420-board', ['glass'], lambda f: f in BOARD or f.startswith('wf-')),  # wf-: Wi-Fi's station, before its driver
    ('kiln-zero-ssh', [], lambda f: f == 'zero-ssh'),
    ('vessel-app', ['glass', 'glass-wm', 't420-board', 'kiln-zero-ssh'], lambda f: f == 'app'),
    ('reel-desk', [], lambda f: f.startswith('reel-')),  # reel's decoders, as the desk carries them (the reel library is a --with pea)
    ('quill', [], lambda f: f.startswith('quill-')),
    ('glass-term', ['glass', 'scribe'], lambda f: f == 'glass-term'),
    ('t420-desk', ['vessel-app', 'reel-desk', 'quill', 'glass-term', 't420-board', 'glass-wm', 'kiln-zero-ssh'],
     lambda f: f in DESK),
]
# the last member also takes every unnamed file past the other members' last one
named = {f for f in order if any(pred(f) for _, _, pred in MEMBERS)}
others = [i for i, f in enumerate(order) if any(pred(f) for _, _, pred in MEMBERS[:-1])]
cutoff = max(others) if others else -1
last, last_deps, last_pred = MEMBERS[-1]
MEMBERS[-1] = (last, last_deps,
               lambda f: last_pred(f) or (f not in named and order.index(f) > cutoff))
placed = {}
shutil.rmtree(out, ignore_errors=True)
for name, deps, pred in MEMBERS:
    files = [f for f in order if pred(f)]
    for f in files:
        if f in placed:
            sys.exit('t420-pod-members: %s is in both %s and %s' % (f, placed[f], name))
        placed[f] = name
        dst = os.path.join(out, name, 'src', f + '.lisp')
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy(os.path.join(sys_dir, 'src', f + '.lisp'), dst)
    with open(os.path.join(out, name, name + '.asd'), 'w') as a:
        a.write(';;;; %s: a member of kiln t420\'s desk pod (boot/t420-pod-members.py)\n'
                '(asdf:defsystem :%s\n  :depends-on (%s)\n  :serial t\n'
                '  :components ((:module "src" :serial t :components (%s))))\n'
                % (name, name, ' '.join(':' + d for d in deps), ' '.join('(:file "%s")' % f for f in files)))
    print(name, ','.join(deps))
left = [f for f in order if f not in placed]
if left:
    sys.exit('t420-pod-members: no member holds %s -- place it in MEMBERS' % ' '.join(left))
