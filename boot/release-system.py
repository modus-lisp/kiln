"""release-system.py IMAGE.img DIR BUILD CORE-ID -- the system of the desk image IMAGE (kiln t420 --x64) added to the
update in DIR: \\MODUS.EFI, \\MODUS.SUM and \\CORE.BIN in pieces of 4 MB, each a zlib stream in DIR/system/SHA256.z, and
named by DIR/peas.set, which one signature vouches for (boot/release.lisp).  A desk writes them into the version of its
disk that is not running (vessel src/pc-live-system.lisp, which says what the entry is).  The same image gives the
same octets.
CORE=FILE for IMAGE: a system that is that one file, :CORE, in pieces of 1 MB (a PowerPC Mac's).  Without a peas.set in DIR,
one with no peas is made.  Its desk: modus scripts/ppcmac/ppcmac-slots.lisp."""
import concurrent.futures, hashlib, os, struct, subprocess, sys, tempfile, zlib
PIECE = 4 << 20

def zipped(raw):
    z = zlib.compress(raw, 9)
    if zlib.decompress(z) != raw: raise SystemExit("a piece does not unzip to what it was")
    return z

def first_partition(img):
    with open(img, "rb") as f:
        f.seek(1024); return struct.unpack_from("<Q", f.read(128), 32)[0]

def main(img, out, build, core):
    one, piece = img[5:] if img.startswith("CORE=") else None, PIECE
    if one: piece = 1 << 20
    else: lba = first_partition(img)
    d = os.path.join(out, "system"); os.makedirs(d, exist_ok=True)
    text, total, packed = [], 0, 0
    with tempfile.TemporaryDirectory(dir=out) as t, concurrent.futures.ProcessPoolExecutor(min(8, os.cpu_count() or 1)) as pool:
        for kind, name in (("CORE", one),) if one else (("EFI", "MODUS.EFI"), ("SUM", "MODUS.SUM"), ("CORE", "CORE.BIN")):
            p = one or os.path.join(t, name)
            if not one: subprocess.run(["mcopy", "-n", "-i", "%s@@%d" % (img, lba * 512), "::/" + name, p], check=True, env=dict(os.environ, MTOOLS_SKIP_CHECK="1"))
            data = open(p, "rb").read()
            if not one: os.unlink(p)
            if not data: raise SystemExit("%s is empty" % name)
            raws = [data[i:i + piece] for i in range(0, len(data), piece)]; row = []
            for raw, z in zip(raws, pool.map(zipped, raws)):
                h = hashlib.sha256(z).hexdigest(); packed += len(z)
                with open(os.path.join(d, h + ".z"), "wb") as o: o.write(z)
                row.append('("%s" %d %d "%s")' % (h, len(z), len(raw), hashlib.sha256(raw).hexdigest()))
            total += len(data); text.append("(:%s :SIZE %d :PIECES (%s))" % (kind, len(data), " ".join(row)))
    p = os.path.join(out, "peas.set")
    if one and not os.path.exists(p):
        with open(p, "w") as o: o.write("(:PEA-SET 1 :PEAS ())\n")
    s = open(p, "rb").read().decode("latin-1").rstrip()
    if not s.endswith(")") or ":SYSTEM (" in s: raise SystemExit("peas.set is not a set without a system")
    s = s[:-1] + ' :SYSTEM (:BUILD %s :CORE "%s" :FILES (%s)))\n' % (int(build), core, " ".join(text))
    with open(p + ".new", "wb") as o: o.write(s.encode("latin-1"))
    os.replace(p + ".new", p)
    print("system %s: %d MB, %d MB in %d pieces" % (core[:12], total >> 20, packed >> 20, len(os.listdir(d))))

if __name__ == "__main__":
    main(*sys.argv[1:])
