"""bootstrap-disk.py FIRST EFI SUM CORE CONFIG OUT.img -- the disk of kiln bootstrap: a GPT and one FAT32 partition.
FIRST is modus's first stage (boot/efi-first/BOOTX64.EFI), which starts MODUS.EFI with CORE.BIN.

The file tables are made for 16 GB, in clusters of 2 KB, though the image is as small as its files: started from a
larger disk the partition grows to it, and FAT32 cannot make its table longer than twice in place (vessel
src/pc-partition.lisp).  The files a desk needs besides are in the root directory with nothing in them; the
bootstrap gives them their room (vessel src/pc-bootstrap.lisp).  Every file is read back and compared."""
import os, struct, subprocess, sys, tempfile
FAT, CLUSTER, MB = 32768, 4, 2048                 # sectors of one table, of a cluster, of a megabyte

def main(first, efi, sum_, core, config, out):
    env = dict(os.environ, MTOOLS_SKIP_CHECK='1')
    files = sum(os.path.getsize(f) for f in (efi, sum_, core)) // (MB * 512) + 4
    part = max(files + 2 * FAT // MB + 4, (65600 * CLUSTER + 2 * FAT) // MB + 2)      # FAT32 has 65525 clusters or more
    if os.path.exists(out): os.unlink(out)
    with open(out, 'wb') as f: f.truncate((part + 2) << 20)
    subprocess.run(['/sbin/sfdisk', '-q', out], input='label: gpt\nstart=2048, size=%d, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="modus"\n' % (part * MB),
                   text=True, check=True, stdout=subprocess.DEVNULL)
    at = '%s@@%d' % (out, MB * 512)
    def run(*a): subprocess.run([*a], check=True, env=env)
    run('mformat', '-i', at, '-T', str(part * MB), '-h', '255', '-s', '63', '-H', str(MB), '-F', '-c', str(CLUSTER), '-L', str(FAT), '-v', 'MODUS', '::')
    with open(out, 'rb') as f: f.seek(MB * 512); b = f.read(512)
    if (b[13], b[16], struct.unpack_from('<I', b, 36)[0]) != (CLUSTER, 2, FAT): raise SystemExit('mformat made another volume than was asked for')
    run('mmd', '-i', at, '::/EFI', '::/EFI/BOOT', '::/PEAS')
    with tempfile.TemporaryDirectory(dir=os.path.dirname(out) or '.') as t:
        def made(name, data=b''):
            p = os.path.join(t, name)
            with open(p, 'wb') as f: f.write(data)
            return p
        put = [('EFI/BOOT/BOOTX64.EFI', first), ('MODUS.SUM', sum_), ('MODUS.EFI', efi), ('CORE.BIN', core), ('CONFIG.TXT', config),
               ('SLOT.BIN', made('SLOT.BIN', b'SLOT\1'.ljust(512, b'\0'))),
               ('LOG.TXT', made('LOG.TXT', b'T4LOG 0000000000 bytes, 0 writes: nothing has started yet'.ljust(511) + b'\n' * (2560 * 512 - 511)))]
        put += [(n, made(n)) for n in ('MODUS2.SUM', 'MODUS2.EFI', 'CORE2.BIN', 'DATA.IMG', 'SEED.BIN')]
        for name, src in put: run('mcopy', '-i', at, src, '::/' + name)
        for name, src in put:
            back = os.path.join(t, 'back'); run('mcopy', '-o', '-i', at, '::/' + name, back)
            if open(back, 'rb').read() != open(src, 'rb').read(): raise SystemExit('%s reads back differently' % name)
    print('%s: %d MB, of it %d MB of files' % (out, part + 2, files - 4))

if __name__ == '__main__':
    main(*sys.argv[1:])
