#!/usr/bin/env python3
"""image-deps.py -- the package closure for a modus image, as tarballs.

  image-deps.py --out DIR [--root WORKSPACE] [--lock repos.lock] [--archives DIR ...]
                [--strict] NAME ...

For every NAME and, transitively, every system in its .asd's :depends-on:
  * a modus-lisp repo (a sibling checkout under --root that has NAME.asd) is
    archived with `git archive` at the commit repos.lock pins (HEAD if unlocked),
    so the bytes follow from the commit;
  * otherwise a repo some workspace repo names in its sources.lock (NAME URL COMMIT:
    another project's git repo, e.g. glass-apps' Lem) is fetched into a cache
    ($KILN_SOURCES, default ~/.cache/kiln/sources) and archived at that commit --
    or, when the line ends in a PATH (NAME URL COMMIT PATH: Lem's modes live in
    extensions/*/), the directory at PATH, which holds NAME.asd;
  * otherwise a Quicklisp release is looked up by system name in the --archives
    directories (~/quicklisp/dists/*/archives *.tgz, or a directory of *.tar such
    as modus/test/ladder/tars) and gunzipped to a plain .tar -- or, when Quicklisp
    INSTALLED the release with files its archive lacks (cl-unicode's tables, made at
    its first build), that installed tree is archived instead;
  * otherwise a system the Quicklisp dist's own index names (systems.txt,
    releases.txt: trivia.level0 is in the trivia release) whose release Quicklisp
    has INSTALLED is archived from its tree.  Nothing is installed to resolve a
    name -- the .asd reading here is tolerant and also names what other Lisps'
    #+ branches load (usocket's iolib) -- except the systems a sources.lock lists
    as NAME quicklisp: those are ql:quickload'ed first, once, which installs
    them and their Quicklisp dependencies as Quicklisp itself resolves them;
  * anything else is UNRESOLVED and listed (fatal with --strict).

Writes DIR/<name>.tar for each resolved system, named by the system name a
:depends-on uses (the bare image's ql:quickload fetches <name>.tar by that
name), and prints a JSON manifest: load order (dependencies first), per system
its source, commit, tar sha256 and size, and the unresolved names.

Dependency parsing is a tolerant regex over the .asd, not a Lisp reader: it reads
every :depends-on (...) list, strips #+/#- conditionals' bare feature tokens, and
accepts (:version "x" "1.0") and (:feature ...) forms by taking the system name.
Systems the bare image provides itself (see BUILTIN) are dropped from the order.
"""
import argparse, gzip, hashlib, io, json, os, re, subprocess, sys, tarfile, glob

# Systems that ship INSIDE the bare image (SBCL contribs the compat layer
# provides, or names the image's own runtime answers to); they are never fetched.
BUILTIN = {"sb-bsd-sockets", "sb-posix", "sb-rotate-byte", "sb-concurrency", "sb-introspect",
           "asdf", "uiop"}

# The board's installer holds a whole tarball in its heap, so a repo's fonts and pictures
# (glass ships 3 MB of TTFs) exhaust it before one source file loads.  None of them is source.
MEDIA = (".ttf", ".ttc", ".otf", ".woff", ".woff2", ".png", ".jpg", ".jpeg", ".gif", ".ico", ".webp",
         ".wav", ".mp3", ".ogg", ".opus", ".flac", ".mp4", ".webm", ".mkv", ".pdf")

def strip_media(tar):
    with tarfile.open(tar) as t:
        keep = [(m, t.extractfile(m).read() if m.isfile() else None)
                for m in t.getmembers() if not m.name.lower().endswith(MEDIA)]
    with tarfile.open(tar, "w", format=tarfile.USTAR_FORMAT) as t:
        for m, data in keep:
            t.addfile(m, io.BytesIO(data) if data is not None else None)

def sha256(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""): h.update(b)
    return h.hexdigest()

OTHER_LISPS = "allegro|ccl|clozure|ecl|abcl|clisp|cmucl?|clasp|lispworks|mkcl|genera|scl|corman|mezzano"

def split_list(text, at):
    """The list whose elements start at AT, just past its "(": the text of its atoms, and the text of
    each sublist (its own sublists in it, without their parentheses)."""
    atoms, subs, depth = [], [], 0
    for tok in re.finditer(r'"(?:[^"\\]|\\.)*"|#[+-]\s*\([^()]*\)|[()]|[^()"]+?(?=[()"]|#[+-]\s*\(|$)', text[at:], flags=re.S):
        t = tok.group(0)
        if t == "(":
            depth += 1
            if depth == 1: subs.append("")
        elif t == ")":
            if depth == 0: break
            depth -= 1; atoms.append(" ")
        elif depth: subs[-1] += " " + t + " "
        elif not re.match(r"#[+-]\s*\(", t): atoms.append(t)
    return "".join(atoms), [x.strip() for x in subs]

def drop_components(b):
    """B without its :components (...) lists, wherever they are in the defsystem."""
    out, i = [], 0
    for m in re.finditer(r":components\s*\(", b, flags=re.I):
        if m.start() < i: continue
        out.append(b[i:m.start()])
        depth, j = 0, m.end() - 1
        while j < len(b):
            if b[j] == "(": depth += 1
            elif b[j] == ")":
                depth -= 1
                if depth == 0: break
            elif b[j] == '"':
                j += 1
                while j < len(b) and b[j] != '"': j += 2 if b[j] == "\\" else 1
            j += 1
        i = j + 1
    out.append(b[i:])
    return "".join(out)

def depends_on(asd_text, system):
    """Names in the :depends-on lists of the defsystem for SYSTEM (or all, if the
    file has one defsystem)."""
    text = re.sub(r";[^\n]*", "", asd_text)
    # isolate the defsystem for this name when there are several
    # (defsystem ...) or (asdf:defsystem ...): cl-marmot spells it the second way
    blocks = re.split(r"\((?:asdf:)?defsystem\s+", text, flags=re.I)[1:]
    chosen = [b for b in blocks if re.match(r'"?([^\s")]+)"?', b) and
              re.match(r'"?([^\s")]+)"?', b).group(1).lower().lstrip("#:") == system.lower()]
    if not chosen: chosen = blocks
    deps = []
    for b in chosen:
        b = drop_components(b)   # not the per-file :depends-on inside :components (before or after it)
        for m in re.finditer(r":depends-on\s*\(", b, flags=re.I):
            body, subs = split_list(b, m.end())
            body = re.sub(r"#[+-]\s*[^\s()]*", " ", body)          # feature conditionals
            for sub in subs:       # (:version "x" "1") / (:feature :sbcl (:require "x")), nested or not
                if re.match(r":feature\s+:(%s)\b" % OTHER_LISPS, sub, flags=re.I): continue
                toks = re.findall(r'"([^"]+)"|([A-Za-z0-9*+.:/_-]+)', sub)
                names = [q or w for q, w in toks if (q or w).lower() not in (":version", ":feature", ":require")]
                if names: deps.append((names[0] if sub.lower().startswith(":version") else names[-1]).lstrip("#:"))
            for q, w in re.findall(r'"([^"]+)"|([A-Za-z0-9*+.:/_-]+)', body):
                n = (q or w).lstrip("#:")
                if n and not n.startswith(":"): deps.append(n)
    out = []
    for d in deps:
        d = d.lower()
        if d not in out: out.append(d)
    return out

def read_lock(path):
    pins = {}
    if path and os.path.exists(path):
        for line in open(path):
            line = line.split("#")[0].split()
            if len(line) >= 3: pins[line[0]] = line[2]
    return pins

def find_repo(root, name):
    """(REPO, SUB): the checkout holding NAME.asd, and the directory in it that does ("" for its
    top), or (None, "")."""
    d = os.path.join(root, name)
    if os.path.isfile(os.path.join(d, name + ".asd")): return d, ""
    # a system named like a repo's secondary system: search sibling .asd files
    for asd in glob.glob(os.path.join(root, "*", name + ".asd")):
        return os.path.dirname(asd), ""
    # ... or one in a directory of its own in a repo (warp/media/warp-media.asd): that directory
    # is the system's tarball, as a sources.lock PATH is
    for asd in sorted(glob.glob(os.path.join(root, "*", "*", name + ".asd"))):
        sub = os.path.dirname(asd); repo = os.path.dirname(sub)
        if os.path.exists(os.path.join(repo, ".git")):
            return repo, os.path.basename(sub)
    return None, ""

def find_archive(dirs, name):
    cands = []
    stems = [name] + ([name.split(".")[-1]] if "." in name else [])   # com.inuoe.jzon ships as jzon-vX.tgz
    for d in dirs:
      for name in stems:
        cands += glob.glob(os.path.join(d, name + ".tar"))
        cands += glob.glob(os.path.join(d, name + "-*.tgz")) + glob.glob(os.path.join(d, name + "-*.tar.gz"))
    # exact-name .tar first, then the newest looking tgz
    cands.sort(key=lambda p: (not p.endswith(".tar"), p))
    return cands[0] if cands else None

# ---- another project's git repo, named in a workspace repo's sources.lock ----------------

def read_sources(root):
    """From every ROOT/*/sources.lock: NAME -> dict(url, commit, by) for its git lines
    (NAME URL COMMIT; the first naming wins), and the names of its Quicklisp lines
    (NAME quicklisp)."""
    src, ql = {}, []
    for f in sorted(glob.glob(os.path.join(root, "*", "sources.lock"))):
        for line in open(f):
            line = line.split("#")[0].split()
            if len(line) == 2 and line[1] == "quicklisp":
                if line[0] not in ql: ql.append(line[0])
            elif len(line) >= 3:
                src.setdefault(line[0], dict(url=line[1], commit=line[2],
                                             path=line[3].strip("/") if len(line) >= 4 else "",
                                             by=os.path.basename(os.path.dirname(f))))
    return src, ql

def source_repo(name, s):
    """A bare cache repo holding S's commit (fetched once): its path.  One per repository,
    named by the URL's last part, so the systems in one repository's subdirectories share it."""
    cache = os.environ.get("KILN_SOURCES", os.path.expanduser("~/.cache/kiln/sources"))
    repo = os.path.join(cache, re.sub(r"\.git$", "", s["url"].rstrip("/").split("/")[-1]) + ".git")
    if not os.path.isdir(repo):
        os.makedirs(cache, exist_ok=True)
        subprocess.check_call(["git", "init", "-q", "--bare", repo])
    def have():
        return subprocess.run(["git", "-C", repo, "cat-file", "-e", s["commit"] + "^{commit}"],
                              capture_output=True).returncode == 0
    if not have():
        # the one commit, shallow; a server that will not hand out a commit by name gets a full fetch
        if subprocess.run(["git", "-C", repo, "fetch", "-q", "--depth", "1", s["url"], s["commit"]]).returncode != 0 or not have():
            subprocess.check_call(["git", "-C", repo, "fetch", "-q", s["url"], "+refs/heads/*:refs/heads/*"])
    if not have():
        raise SystemExit("image-deps: %s (%s's sources.lock) has no commit %s" % (s["url"], s["by"], s["commit"]))
    return repo

# ---- Quicklisp, by its dist's index -------------------------------------------------------

_ql = None
def ql_index():
    """system -> (dist dir, project); project -> (dist dir, url, prefix), over ~/quicklisp/dists."""
    global _ql
    if _ql is None:
        systems, releases = {}, {}
        for d in sorted(glob.glob(os.path.expanduser("~/quicklisp/dists/*"))):
            st, rt = os.path.join(d, "systems.txt"), os.path.join(d, "releases.txt")
            if not (os.path.isfile(st) and os.path.isfile(rt)): continue
            for line in open(st):
                f = line.split()
                if len(f) >= 3 and not f[0].startswith("#"): systems.setdefault(f[2], (d, f[0]))
            for line in open(rt):
                f = line.split()
                if len(f) >= 6 and not f[0].startswith("#"): releases.setdefault((d, f[0]), (f[1], f[5]))
        _ql = (systems, releases)
    return _ql

def ql_tree(name):
    """Where Quicklisp installs the release holding system NAME: (tree, its folder name), or None."""
    systems, releases = ql_index()
    if name not in systems: return None
    d, project = systems[name]
    if (d, project) not in releases: return None
    url, prefix = releases[(d, project)]
    return os.path.join(d, "software", prefix), prefix

def tree_tar(tree, prefix, out):
    """TREE as a tar under PREFIX/, the same bytes every time (sorted, no times or owners)."""
    with tarfile.open(out, "w", format=tarfile.USTAR_FORMAT) as tf:
        for dp, dns, fns in os.walk(tree):
            dns.sort()
            for fn in sorted(fns):
                p = os.path.join(dp, fn)
                ti = tf.gettarinfo(p, arcname=os.path.join(prefix, os.path.relpath(p, tree)))
                ti.mtime = 0; ti.uid = ti.gid = 0; ti.uname = ti.gname = ""
                with open(p, "rb") as f: tf.addfile(ti, f)

def tree_has_more(tree, arc):
    """Whether the installed TREE holds files the release archive ARC does not."""
    with tarfile.open(arc) as tf:
        inarc = {m.name.split("/", 1)[1] for m in tf.getmembers() if m.isfile() and "/" in m.name}
    for dp, dns, fns in os.walk(tree):
        for fn in fns:
            if os.path.relpath(os.path.join(dp, fn), tree) not in inarc: return True
    return False

def ql_install(names):
    """Have Quicklisp install NAMES (sources.lock's quicklisp lines) whose releases it has not:
    download, unpack, their dependencies, and a first build, which some releases need to make
    files (cl-unicode's tables).  One SBCL for all of them."""
    want = [n for n in names if ql_tree(n) and not os.path.isdir(ql_tree(n)[0])]
    if not want: return
    print("image-deps: Quicklisp installs %s" % " ".join(want), file=sys.stderr)
    setup = os.path.expanduser("~/quicklisp/setup.lisp")
    subprocess.run([os.environ.get("KILN_SBCL", "sbcl"), "--non-interactive", "--load", setup,
                    "--eval", "(dolist (s '(%s)) (ignore-errors (ql:quickload s :silent t)))"
                              % " ".join('"%s"' % n for n in want)],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def asd_from_tar(path, name):
    with tarfile.open(path) as tf:
        for m in tf.getmembers():
            if m.name.endswith("/" + name + ".asd") or m.name == name + ".asd":
                return tf.extractfile(m).read().decode("utf-8", "replace")
    return ""

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True); ap.add_argument("--root", default=os.environ.get("KILN_ROOT", os.path.expanduser("~/modus-lisp")))
    ap.add_argument("--lock", default=None); ap.add_argument("--archives", action="append", default=[])
    ap.add_argument("--strict", action="store_true"); ap.add_argument("names", nargs="*")
    a = ap.parse_args()
    archives = a.archives + glob.glob(os.path.expanduser("~/quicklisp/dists/*/archives"))
    pins = read_lock(a.lock); os.makedirs(a.out, exist_ok=True)
    sources, ql_wanted = read_sources(a.root)
    for n, src in sources.items(): pins.setdefault(n, src["commit"])   # a checkout of one, too
    ql_install(ql_wanted)
    order, info, unresolved, seen, asds = [], {}, [], set(), {}
    def visit(name, via):
        # A SUB-SYSTEM (seal/http) lives in its base's repo and .asd: resolve the
        # base, then the sub-system's own :depends-on, and list it after them with
        # a copy of the base tarball at <base>/<sub>.tar -- the bare image installs
        # one SYSTEM per tarball, so cl-nostr's "seal/http" went missing when it
        # was folded into "seal" (seal.http:get-string, a reader error).
        full = name.lower(); base = full.split("/")[0]
        if full == base:
            visit_base(base, via); return
        # ASDF semantics: loading BASE/SUB does not load BASE.  The base's repo is FETCHED
        # (its tarball carries the sub-system's files) but only the sub-system's own
        # :depends-on are followed -- glass-webrtc/nostr-lean must not drag in
        # glass-webrtc's whole media stack.  A sub-system that needs its base says so.
        fetch_base(base, via)
        if full in seen or base not in asds: return
        seen.add(full)
        sub_deps = depends_on(asds[base], full)
        for d in sub_deps:
            visit(d, full)          # including the base itself, when the sub-system declares it
        tar = os.path.join(a.out, full + ".tar")
        os.makedirs(os.path.dirname(tar), exist_ok=True)
        with open(os.path.join(a.out, base + ".tar"), "rb") as s, open(tar, "wb") as d: d.write(s.read())
        info[full] = dict(source=info[base]["source"], commit=info[base]["commit"], subsystem_of=base,
                          depends_on=sub_deps,
                          tar=full + ".tar", sha256=sha256(tar), bytes=os.path.getsize(tar))
        order.append(full)
    fetched = set()
    def visit_base(name, via):
        if name in seen or name in BUILTIN: return
        seen.add(name)
        if not fetch_base(name, via): return
        deps = depends_on(asds[name], name)
        info[name].update(depends_on=deps)
        for d in deps: visit(d, name)
        tar = os.path.join(a.out, name + ".tar")
        info[name].update(tar=os.path.basename(tar), sha256=sha256(tar), bytes=os.path.getsize(tar))
        order.append(name)
    def fetch_base(name, via):
        """Archive NAME's repo (or copy its archive) to <out>/NAME.tar and read its .asd,
        once.  True when there is one."""
        if name in BUILTIN: return False
        if name in fetched: return name in asds
        fetched.add(name)
        repo, sub = find_repo(a.root, name)
        if repo:
            head = subprocess.check_output(["git", "-C", repo, "rev-parse", "HEAD"]).decode().strip()
            pin = pins.get(os.path.basename(repo)); note = None
            commit = pin or head
            if pin and subprocess.run(["git", "-C", repo, "cat-file", "-e", pin + "^{commit}"], capture_output=True).returncode != 0:
                # the lock names a commit this checkout has not fetched: say so and
                # archive what IS here, so the manifest never claims the pin.
                note = "lock pins %s, not present locally; archived HEAD" % pin; commit = head
            tar = os.path.join(a.out, name + ".tar")
            with open(tar, "wb") as f:
                subprocess.check_call(["git", "-C", repo, "archive", "--format=tar", "--prefix=%s/" % name,
                                       commit + (":" + sub if sub else "")], stdout=f)
            strip_media(tar)
            asd = subprocess.check_output(["git", "-C", repo, "show", "%s:%s%s.asd" % (commit, sub + "/" if sub else "", name)]).decode("utf-8", "replace")
            info[name] = dict(source="modus-lisp/" + os.path.basename(repo) + ("/" + sub if sub else ""), commit=commit, note=note)
        elif name in sources:
            src = sources[name]; cache = source_repo(name, src)
            tree = src["commit"] + (":" + src["path"] if src["path"] else "")
            tar = os.path.join(a.out, name + ".tar")
            with open(tar, "wb") as f:
                subprocess.check_call(["git", "-C", cache, "archive", "--format=tar", "--prefix=%s/" % name, tree], stdout=f)
            strip_media(tar)
            asd = subprocess.check_output(["git", "-C", cache, "show", "%s/%s.asd" % (tree, name) if src["path"] else "%s:%s.asd" % (tree, name)]).decode("utf-8", "replace")
            info[name] = dict(source=src["url"] + ("/" + src["path"] if src["path"] else ""), commit=src["commit"],
                              note="sources.lock of " + src["by"])
        else:
            arc = find_archive(archives, name)
            tree = ql_tree(name)
            tar = os.path.join(a.out, name + ".tar")
            if arc and tree and os.path.isdir(tree[0]) and not arc.endswith(".tar") and tree_has_more(tree[0], arc):
                tree_tar(tree[0], tree[1], tar)
                info[name] = dict(source=tree[1], commit=None, note="Quicklisp's installed tree: files its archive lacks")
            elif arc:
                if arc.endswith(".tar"):
                    with open(arc, "rb") as s, open(tar, "wb") as d: d.write(s.read())
                else:
                    with gzip.open(arc, "rb") as s, open(tar, "wb") as d: d.write(s.read())
                info[name] = dict(source=os.path.basename(arc), commit=None)
            elif tree and os.path.isdir(tree[0]):
                tree_tar(tree[0], tree[1], tar)
                info[name] = dict(source=tree[1], commit=None, note="Quicklisp's installed tree")
            else:
                unresolved.append(dict(name=name, needed_by=via)); return
            asd = asd_from_tar(tar, name)
        asds[name] = asd
        return True
    for n in a.names: visit(n, None)
    man = dict(order=order, systems=info, unresolved=unresolved)
    print(json.dumps(man, indent=1))
    if unresolved and a.strict: sys.exit(1)

if __name__ == "__main__": main()
