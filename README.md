# kiln

**A Common Lisp personal computer, fired on your own machine.**

`kiln` takes the [modus-lisp](https://github.com/modus-lisp) workspace — a
from-scratch desktop environment, its window manager, its text rasterizer, its
TLS stack, its git, its browser — and sets it up and runs it here, on SBCL. It
puts a real OPEN LOOK desktop in a window on your screen, or serves it over VNC.

On Windows it needs no SBCL, git or bash: see [On Windows](#on-windows-with-nothing-but-modusexe).
Only want a Lisp REPL or the desktop? The [release zip](https://github.com/modus-lisp/dist/tree/main/bin)
has both ready to run, with no build.

```sh
bin/kiln build         # once — sets THIS machine up: the workspace, and a core
bin/kiln local --view  # the desktop, in a window here
bin/kiln desktop       # ...or the works: a window, a Lisp listener, voice and ears
```

There was a container image as well (`kiln container`, `kiln vnc`, and a `kiln run` that
started it); it was dropped on 2026-12-01. Everything it did, `kiln local` does on this
machine. `kiln run` now runs a program from the workspace (below).

A kiln is where you fire what you've shaped — the step that turns worked clay
into something that holds its form. The workspace is the clay; this is the
firing.

## What comes up

glass's own window manager ([glass/wm](https://github.com/modus-lisp/glass)): an
OPEN LOOK workspace with a root menu — Clock, Notes, Paint, Media, a Lisp
listener, a terminal, a web browser ([loom](https://github.com/modus-lisp/loom)),
a file browser ([warren](https://github.com/modus-lisp/warren)), Podcasts, Speak,
Listen, Mixer, Remote. Text is anti-aliased and gamma-correct via
[scribe](https://github.com/modus-lisp/scribe); the display is
[glass](https://github.com/modus-lisp/glass), a clean-room RFB server with no
libvncserver and no X11 anywhere in the picture. No McCLIM either: the McCLIM
desktop that came before lives in
[glass-mcclim](https://github.com/modus-lisp/glass-mcclim), for legacy CLIM apps.

With `--control`, a desktop opens a control socket, so you can reach into a
*running* session without restarting it:

```sh
bin/kiln eval '(glass:perf-report)'
bin/kiln eval '(wm-session-call nil (lambda (wm) (wm-open wm "Files")))'
```

## The build bootstraps itself in Lisp

`kiln build` **checks the org out of GitHub using the org's own git
implementation.**

[cairn](https://github.com/modus-lisp/cairn) is git in pure Common Lisp — the
object model, the pack format, delta resolution, the smart-HTTP transfer
protocol — cloning over HTTPS on [seal](https://github.com/modus-lisp/seal)'s
TLS 1.3, which runs on [natrium](https://github.com/modus-lisp/natrium)'s
crypto. So the clone travels `cairn → seal → natrium` and never leaves Lisp.

cairn can't clone itself into existence, so exactly six repos arrive as
tarballs first — cairn, seal, conch, cram, natrium, and cl-transport (for a
build behind a proxy), a closure with no third-party dependencies at all. From
there Lisp takes over and clones the rest, each pinned to the commit in
[`repos.lock`](repos.lock):

```
seed.sh        6 tarballs, ~2 MB          the only non-Lisp fetch
clone-org.lisp every repo, cairn, 4 jobs  every one of them by cairn
build.lisp     load the world, dump core  so startup is ~1s, not ~1min
```

Behind a proxy, set `HTTPS_PROXY` (an `http://` proxy that tunnels with CONNECT);
the clones go through it on cl-transport.

`repos.lock` is refreshed the same way — `bin/kiln lock` reads each repo's
`info/refs` through cairn, one HTTPS GET apiece. No GitHub API, no token, no
rate limit.

## Working on the whole org

`kiln build` fetches the pinned set to make a core. To *work* on modus-lisp you
want every repo as a live checkout, beside kiln, and current:

```sh
bin/kiln sync            # into kiln's parent directory
bin/kiln sync ~/src      # or anywhere
bin/kiln sync --locked   # only the repos in repos.lock
```

A missing repo is cloned. A present one is fetched and fast-forwarded only when
nothing can be lost: it is on a branch that tracks an upstream, nothing tracked
is modified, and the upstream contains every local commit. Anything else is
left as it is and listed with the reason — uncommitted changes, diverged, a
branch with no upstream. It never resets, stashes, switches a branch or
deletes. The repo list is the org's, from GitHub's API (`GITHUB_TOKEN` is sent
if set); `--ssh` clones over SSH, `--jobs=N` sets the parallelism (8).

To run the org's CI here: `bin/ci` runs every repo's `bin/test` and each of its
commands' `--help`, as each repo's workflow does, then kiln's own checks; `bin/ci
REPO...` runs just those. `bin/ci --fresh DIR` first makes DIR a fresh workspace from
`repos.lock`'s pins (`--local`: from your unpushed commits), and `--full` adds
the fresh-Mac build and a desktop over its control socket -- the one check CI does not run,
since GitHub runs Linux only. kiln's own tests are `bin/test`.

## Commands

| | |
|---|---|
| `kiln build` | set this machine up: the workspace, and a core to run it from |
| `kiln local` | run the desktop here — `--view`, `--vnc`, `--vnc-socket`, `--control`, `--audio`, ... ([below](#on-this-machine)) |
| `kiln desktop` | the works: a window, a Lisp listener, voice and ears |
| `kiln eval '(form)'` | evaluate in the **running** desktop (one started with `--control`), live |
| `kiln sessions` | the sessions on this machine, and which are running |
| `kiln bundle [--zip]` | the sources + a launcher, in a folder you can move |
| `kiln image TARGET` | **bare-metal** modus: build the kernel, boot it under QEMU, check a probe ([below](#the-attestable-image)) |
| `kiln ios`, `android`, `mac`, `t420`, `ppcmac` | the desk on a phone, a Mac app, a PC, a PowerPC Mac |
| `kiln lock` | refresh `repos.lock` from the org's live refs |
| `kiln sync [DIR]` | every org repo beside kiln: clone what's missing, fast-forward what's safe |
| `kiln run NAME [ARG ...]` | `NAME/bin/NAME` from the workspace (`MODUS_LISP`, default kiln's parent) |
| `kiln path [--bin]` | the workspace's checkouts (or their `bin`s), joined as the host joins a path |
| `kiln patch [DIR]` | every local branch's commits that no remote has, in every checkout, as `git am` patches in `DIR/REPO/BRANCH` (for a machine that cannot push); a commit a remote has under another id, as after a rebase upstream, is left out and counted |
| `modus.exe --kiln sync` / `windows` | the same on Windows, with nothing else installed ([below](#on-windows-with-nothing-but-modusexe)) |

## The attestable image

`kiln image TARGET` makes the bare-metal artifacts
([modus/docs/snp-guest.md](https://github.com/modus-lisp/modus/blob/main/docs/snp-guest.md)):
a **bare-metal** modus, no Linux under it, with the packages you name already
loaded — or, for `nitro`, the hosted modus as an AWS Nitro Enclave image. Three
targets: `x64-uefi`, the SEV-SNP image; `zero2w`, the Raspberry Pi 3B / Zero 2 W
kernel the board netboots; and `nitro`, an EIF built from AWS's boot blobs with
no Docker and no nitro-cli
([modus/docs/nitro-enclaves.md](https://github.com/modus-lisp/modus/blob/main/docs/nitro-enclaves.md)).
It runs on this machine:
it needs SBCL to build, QEMU to boot, and the workspace checkouts to archive
packages from (`bin/kiln sync`).  On Debian or
Ubuntu, x64-uefi needs `sbcl qemu-system-x86 ovmf mtools python3`; no KVM is
required — under TCG the whole run takes about five minutes.

**This is also the way to run bare-metal modus at all**, attestation or not:
`--with` is optional, and `kiln image x64-uefi --probe='(expt 2 100)' --expect=1267650600228229401496703205376`
builds the real CL image, boots it, restores a core and checks the answer.
The `generic.efi` it leaves behind boots to a serial REPL with
`modus/scripts/run-uefi-cl.sh generic.efi`.  (modus's own `scripts/run.sh
x64-repl` is the legacy mini-Lisp, not this.)

```sh
kiln image x64-uefi --with=alexandria --probe='(alexandria:iota 3)' --expect='(0 1 2)'
kiln image x64-uefi --with=cl-deposits --snp=test --ddc --out=./deposits-image
kiln image zero2w   --with=alexandria --probe='(alexandria:iota 3)' --expect='(0 1 2)' --stage=modus-pi
kiln image nitro    --with=alexandria          # modus.eif + pcrs.json; the packages are inside the measured ramdisk
```

Two files come out per target, and both are measurable:

- the kernel — `generic.efi` for x64-uefi (built by SBCL; its hash is what an
  SNP launch measures via `-kernel` under the AmdSev OVMF, and `--ddc` proves
  modus's own compiler produces the same bytes twice), or `kernel8.img` plus its
  gzip for zero2w (the chainload layout netboot's `go 0x300000` expects, with
  the runbook's verified flag set).
- `modus.core` — a `save-and-die` heap snapshot taken on **that** kernel under
  QEMU after installing every `--with` system and its dependency closure, pulled
  out of guest RAM (QMP on x64, the gdbstub on the Pi, whose QEMU has no NIC so
  the tarballs are placed in RAM instead of fetched). Booting the same kernel
  with the core back in RAM (`0x20000000` on x64, `0x18000000` on the Pi) comes
  up with the packages live and no reload; the `--probe` form must answer
  `--expect` from the restored core.

`manifest.json` records every hash and pin: both artifacts, the load order, each
tarball's sha256 and where it came from — a modus-lisp repo at the commit
`repos.lock` pins (`git archive`, so the bytes follow from the commit) or a
Quicklisp release from `~/quicklisp` — plus the build flags and both commits.
What cannot be found is listed as unresolved rather than guessed (`--strict`
makes it fatal). `boot/image-deps.py` is the resolver and `t/run-tests.sh`
checks it.

The core is attested by hash in the manifest and is not reproducible run to
run (two runs differ by tens of KB; timing and hash-table order reach the heap),
so pin a core you produced or audited; the DDC property is the kernel's.
`--stage=HOST` copies the Zero's two files into the rig's `/srv/tftp`; the
netboot itself stays a deliberate step
([the runbook](https://github.com/modus-lisp/modus/blob/main/docs/reel-on-zero/BOARD-RUNBOOK.md)).
Folding the core into a measured image is the next step on x64, and a real SNP
host the one after.

## The Zero

### A card, from a fresh clone

```sh
git clone https://github.com/modus-lisp/kiln && cd kiln
bin/kiln zero --sd-image=zero.img        # ~40 min, no board needed
sudo dd if=zero.img of=/dev/sdX bs=4M conv=fsync status=progress
```

That is the whole of it: every repo is fetched at `repos.lock`'s pin into
`~/.kiln/src` (from a sibling checkout that has the commit, else from GitHub),
the board image is built, the desk is installed, compiled native and saved under
QEMU, and the card is one FAT32 partition with the Raspberry Pi firmware, the
kernel, the core and a `config.txt`.  It needs `sbcl`, `git`, `python3`, `curl`,
`qemu-system-aarch64` (with its `raspi3b` machine) and `mtools`; it says which
are missing before it starts.  Put the card in a Zero 2 W with HDMI and a USB hub
holding a keyboard, a mouse and an Ethernet adapter: the desk comes up in about a minute.

At power-on, before the desk, the card reads its `cmdline.txt` and brings itself
onto the network: DHCP (else 10.0.0.2 via 10.0.0.1), an SSH server with a host key
of its own that accepts only the keys you name, and -- once SNTP has set the clock --
a NIP-17 gift-wrapped private message to you on your relays saying where it came up:
its address, npub and SSH host key fingerprint.  Say who and where when you build:

```sh
bin/kiln zero --sd-image=zero.img --owner=npub1... --relay=wss://relay.example \
    --ssh-key=~/.ssh/id_ed25519.pub [--nsec-file=board.nsec]
```

or edit `cmdline.txt` on the card afterwards -- one line, lists comma-separated:
`NET=dhcp OWNER=npub1... RELAYS=wss://a,wss://b SSH_KEYS=AAAAC3Nza... NSEC=nsec1...`
(`SSH_KEYS` is the base64 field of each `ssh-ed25519` line; `DESK=off` makes a
headless board).  Without `NSEC` the board's npub and host key are new at every
boot; with it both are stable.  Without `SSH_KEYS` its SSH accepts no one.  `~` or `/`
opens a Terminal (a Lisp listener; `(ssh "user@host")` in it is an SSH client).
`--workspace` builds from the sibling checkouts as they are instead of the pins.

### Over the board's link

`kiln zero` puts the desk -- with `--media`, the media player -- on a Raspberry Pi
Zero 2 W running bare-metal modus: its HDMI screen, its USB keyboard and mouse.
The Zero cannot build, so kiln assembles one system here and the board installs it
over its link from the machine it is wired to (`--builder`, a Pi 5 at 10.0.0.1).
Installing compiles everything on the Zero's A53: about half an hour.

A **core** skips that.  `--build-core` installs the same system under QEMU
raspi3b on the same board image, `jit-eager`s it and saves it (modus's
`test/run-rpi-core.sh`, ~50 min, no board needed); `--core` then netboots the
image with the core and only fetches the clips:

```sh
kiln zero --media --netboot=board.img.gz --build-core=media.core
kiln zero --media --netboot=board.img.gz --core=media.core --builder=modus@modus-pi   # ~3 min
```

The core must be native: hot-only JIT promotes a form evaluated twice, never a
function called often, so a core saved without `jit-eager` restores every DEFUN
interpreted.  Native, the media core is ~74 MB, and it loads at 0x18000000: it
fits only with `gpu_mem=32` in the Zero's `config.txt` (480 MiB; the 448 MiB
default leaves a 64 MB slot).

## A native window

```sh
bin/kiln local --view      # the desktop, and a window onto it, in one process
bin/kiln local --vnc       # ...or served on 5900+N, for any VNC client
```

`kiln local --view` runs the desktop and [glass-sdl](https://github.com/modus-lisp/glass-sdl)'s
window in one SBCL process: SDL owns the main thread, because Cocoa insists, and the
window manager's listener takes another. Today the window reads the screen over a 0600
socket file in glass's runtime directory: glass-sdl's wire-free path (reading the
framebuffer where it already is) was written for the McCLIM desktop's seats, and
glass/wm does not offer it yet. Until it does, dragging the window's edge scales the
picture rather than resizing the desktop. Sound plays in-process either way.

That wire-free shape is the one the hardware is aimed at. On modus there is no socket
to have and no second process to be: the desktop draws into `glass/fb` and something
puts it on a screen. Here that something is SDL; there it is the screen.

It needs libSDL2 (`brew install sdl2`). That is the one FFI in the workspace and the
right place for it: glass is a framebuffer and an RFB server in Common Lisp, but
putting its pixels on a screen means asking somebody else's window server, and on a
hosted OS that is always C.

## On this machine

`kiln local` is your user, your files, your ports — no isolation. What it gives
instead is that there is nothing to reason about: one SBCL process in `ps`, reading
the checkouts in place, so an edit is live on the next start with nothing to rebuild.

```sh
bin/kiln local --view               # a window
bin/kiln local --vnc --control      # served on 5900+N, with an eval socket
bin/kiln local --rebuild            # re-dump the core
bin/kiln local --help               # everything it can do
```

Nothing is enabled by default: a bare `kiln local` is the core and a REPL. It needs
SBCL and a Quicklisp at `~/quicklisp` (for chipz and jzon). The first run dumps a core
into `~/.kiln`; after that it starts in about a second.

`kiln bundle` packs the sources and a launcher into a folder you can move:

```sh
bin/kiln bundle --zip
```

38 repos, ~85 MB — version control, build artifacts and the external conformance
corpora (test262, wpt) are left out, since they are most of the bytes and none of
the desktop; `--full` keeps them. The bundle's `kiln-run` builds its core *in the
bundle*, from the bundle's own sources, so it works wherever you unpack it — the
fonts resolve to the copy sitting next to them. `repos.lock` travels
with it, recording the commit each repo came from.

## On Windows, with nothing but modus.exe

On Windows you don't need git, bash, SBCL or administrator rights. All you need is
`modus-kiln-windows-x64.exe` from the newest dated folder in
[modus-lisp/dist `bin/`](https://github.com/modus-lisp/dist/tree/main/bin) (checked against its `SHA256SUMS`): a modus builder with kiln, and kiln's
git (cairn and what it loads), packed inside it as source. Run it from the directory
that is to become the workspace:

```bat
mkdir modus-lisp & cd modus-lisp
modus-kiln-windows-x64.exe --kiln sync      &REM every repo in repos.lock, cloned with cairn
modus-kiln-windows-x64.exe --kiln windows   &REM sync, build modus.exe from the checkout, install
modus-kiln-windows-x64.exe --kiln help
```

Expect it to take a while the first time: on one PC, `sync` took about 29 minutes (most of it
fetching full histories) and `windows` about 46 more.  If you only want to run Lisp, the
release zip's `repl.cmd` needs neither.

`sync` clones whatever is missing and fast-forwards whatever can be fast-forwarded
safely. It leaves alone anything with uncommitted changes, a detached HEAD or a diverged branch.
`windows` syncs the workspace, then builds modus.exe from the workspace's modus checkout
with the executable it runs in, in two stages. It installs the result as
`%LOCALAPPDATA%\Programs\Vessel\vessel.exe` and puts Hello 3D, Storybook and chirp in
the Start menu. `--no-sync`, `--no-build` and `--dest=DIR` change those steps.
`sync` fetches kiln too, so `kiln\bin\kiln.cmd run NAME` and `path` work from then on
(`--kiln run` and `--kiln path` are the same, starting slower).
`--workspace=DIR`, given before the command, names a workspace other than the current
directory.

The first run unpacks the sources into `%LOCALAPPDATA%\modus\kiln\` and compiles cairn
once. Later runs start from modus's FASL cache. `boot/bundle.lisp` builds the
executable from any modus builder:

```sh
modus --script kiln/boot/bundle.lisp modus-builder-windows-x64.exe modus-kiln-windows-x64.exe
```

The bundler sorts the pack, so SBCL and modus make the same bytes from the same workspace.

## Ports

Every port is derived from the display (`--display=N`, or `GLASS_DISPLAY`; default 1),
X-style, so a second desktop is one flag rather than an edited file:

| | port | display 1 |
|---|---|---|
| VNC / RFB (`--vnc`) | `5900 + N` | 5901 |
| session audio (`--audio`) | `5910 + N` | 5911 |
| control + eval (`--control=PORT`) | `4008 + N` | 4009 |
| browser gateway (`--gateway`) | `8764 + N` | 8765 |
| ssh control plane (`--ssh`) | `2221 + N` | 2222 |

```sh
bin/kiln local --display=2 --vnc   # a second desktop, on 5902
```

Display 1 keeps the numbers it has always had. Everything binds 127.0.0.1 unless
`--expose` says otherwise.

`~/.kiln` is shared between displays on purpose — it is the *machine's* state, not a
session's: the saved core, the sessions, the `.config`. What is per-display is keyed by
display (`boot-N.lisp`, `session-N.log`).

**Before running two:** a second `kiln local` on the *same* display overwrites the
first's `boot-N.lisp`, and nothing warns you — give the second its own display.

Those are the *port* spellings. A socket file is better wherever the client is local:
nothing to publish and no interface to get wrong, and its 0600 mode is the access
control. `--vnc-socket` and a bare `--control` put them in glass's runtime directory
(`~/.glass/run` on a Mac), named for the display, with the other endpoints beside the
screen rather than counted from it:

| | socket | display 1 |
|---|---|---|
| screen / RFB | `kiln-N.rfb` | `~/.glass/run/kiln-1.rfb` |
| session audio | `kiln-N.audio` | `~/.glass/run/kiln-1.audio` |
| microphone | `kiln-N.mic` | `~/.glass/run/kiln-1.mic` |
| admission | `kiln-N.admit` | `~/.glass/run/kiln-1.admit` |
| control + eval | `kiln-N.control` | `~/.glass/run/kiln-1.control` |

## Sessions

A desktop is a **session**, and a session is an identity. One nsec per session, minted
when it starts, and the session's **name is that key read back as words**:

```sh
bin/kiln local --view
  kiln: session  grant-large-decrease (new)
  kiln:          npub1vkh6fe9hrdl47jsjje3escj3fn58alj38armm7nhagvkxryl4wxsregnjj
```

Three BIP-39 words, derived from the pubkey — so the name is not a label attached to
an identity, it is a short reading *of* one. It can be said down a phone, typed without
spelling, and checked against the npub rather than merely associated with it. It is
also what the desktop writes in its lower-left corner and what an RFB client shows in
its title bar, so a screen says which session it is without being asked.

**New is the default.** `--resume` is how you ask for an old identity — same nsec, so
links already issued still verify and enrolled devices stay enrolled:

```sh
bin/kiln sessions                       # what there is, running or resumable
bin/kiln local --view --resume         # the only idle one; lists them if there is a choice
bin/kiln local --view --resume=grant-large-decrease
bin/kiln local --detach --vnc-socket --nostr --resume
```

Bare `--resume` refuses to guess when more than one session is idle, because the wrong
guess is a desktop wearing somebody else's identity. A name that resolves to nothing is
treated as a typo, not as an instruction to invent a session called that.

**There is no host key.** That is the point rather than an omission. A key per host
presumes two launches on one machine mean something to each other, and they do not —
they are two desktops sharing a kernel. It also produced a real failure: two processes
holding one identity, both answering the same offer, and a phone getting whichever
replied first. What *can* be shared is a session: several seats watching one session
share its npub, which is the relationship worth being able to prove.

Running one session twice cannot be prevented from here — a second process can always
be started — so it is noticed instead. Each session directory holds a lock naming the
pid that took it, and a launch that finds a live pid there says so loudly rather than
quietly becoming the second voice.

### What is an identity here

| | what it identifies | where it lives |
|---|---|---|
| host | the machine | `~/.kiln/host_ed25519` (SSH host key) |
| **session** | **this desktop** | `~/.kiln/sessions/<name>/nsec` |
| seat | a place at the session | glass's seat key store |
| client | who is sitting there | the enrolment store + allowlist |

Two sessions on one host share **nothing**: no key in common, nothing published or
subscribed with a value in common. Signalling is NIP-59, whose outer event is signed by
an ephemeral key, so a relay sees a wrap addressed to a session npub and a wrap
addressed to a client npub — both as *recipients*, never as signers.

That unlinkability is at the key layer only. Two sessions on one host still connect to
relays from one IP at one time, which correlates them without any shared key; closing
that is an egress question (Tor), not an identity one.

## Reaching it from away

`kiln local --gateway` serves the desktop to a browser on `http://localhost:8765`, which
works because the port is on loopback and `http://localhost` is a secure context. That
is the whole local story, and none of it applies to a desktop you are not sitting at.

For that there is a second gateway in the same process, signalling over nostr:
NIP-59 gift wrap on public relays, so nothing needs a forwarded port, a DNS record
or a certificate. It is off unless asked for, and it needs a wire to the screen:

```sh
bin/kiln local --vnc-socket --nostr=npub1...   # who may connect
```

Three things have to be true, and the desktop tells you which one is missing rather
than failing as a black screen:

1. **An identity**: the session's own (see [Sessions](#sessions)). The desktop and the
   gateway share it — it signs the desktop's events *and* is the HMAC key for login
   codes, so `--resume` is what keeps every link already issued and every enrolled
   device verifying.
2. **An allowlist**: `--nostr=` an npub, a 64-hex pubkey, or a NIP-05 `name@domain`.
   An empty allowlist refuses everyone.
3. **A route**, sometimes. Two peers behind carrier NAT, or on a VPN handing both
   ends addresses neither can route to, will gather candidates and pair with none
   of them: the session authenticates, the screen never arrives. `TURN_ICE="server
   user pass"` gives it the route that always exists, since both ends dial out to it.

The client itself is served down the data channel the phone just opened
(`payload.js`, stream 104). Without it a phone authenticates, gets a session, gets
a screen, and is told *"this desktop is not serving the client"* — a working
connection with nothing to draw with.

Admission is answered by the **desktop**, not the gateway: the allowlist, the
enrolment store and the login tokens live in glass, and the gateway asks. So a
desktop built without `:glass/nostr` refuses every offer no matter what the
gateway is configured with. It is in the core for that reason.

## Startup windows

The desktop comes up as a bare workspace; every app is one right-click away on
the root menu. `--apps` opens windows at startup instead, by their menu labels:

```sh
bin/kiln local --view --apps=Lisp,Files
```

## A PC or Mac card, peas, and a Blossom server

**The image.** One x64 image boots the T420, other UEFI PCs and 64-bit-EFI Macs:

```sh
export KILN_ROOT=~/ws KILN_STATE=~/kstate MODUS_VESSEL=~/ws/vessel CORE_TIMEOUT=14400
bin/kiln t420 --workspace --x64 --peas --public --card=CARD --sd-image=$KILN_STATE/pc.img \
  --with=cl-nostr/blossom-fs --with=glass-webrtc/nostr-lean
```

`--public` leaves out remote control, the seed sector and NTP: use it for any image you hand out.
The `--with` systems add the Blossom client and the sockets it needs. CARD is a directory copied
onto the disk: `CONFIG.TXT` ("name = value" lines), `PEAS/*.pea` (installed at boot), `Media/*`.

**Writing it.** The image is one FAT32 partition. Write the whole thing to a card or USB stick,
check it by reading it back, and eject it:

```sh
sudo dd if=pc.img of=/dev/sdX bs=4M conv=fsync
sudo cmp -n $(stat -c %s pc.img) pc.img /dev/sdX
```

**A PowerPC Mac** (a G4 with 640 MB or more) has the same desk, from the same list of files (vessel's
`src/desk.files`), with its own drivers:

```sh
bin/kiln ppcmac --out=mac --disk=mac.img
```

To put the PC's on an existing FAT32 partition instead (e.g. a spare one on the internal drive),
copy the image's files onto it; a boot manager there (systemd-boot works; GRUB's chainload
does not) starts `\EFI\BOOT\BOOTX64.EFI`:

```sh
off=$(( $(sfdisk -d pc.img | awk -F'[=,]' '/start=/{print $2; exit}') * 512 ))
mcopy -s -i pc.img@@$off ::/ /tmp/pc-files/     # then copy /tmp/pc-files onto the partition
```

The first stage reads `MODUS.EFI`, `CORE.BIN`, `CONFIG.TXT`, `PEAS/` and `Media/` through the
firmware, so the desk needs no driver for that disk. With no data volume the desk keeps its
settings and installs in memory until the next restart: put what should stay in `CONFIG.TXT`
and `PEAS/`.

**From almost nothing.** `kiln bootstrap` makes a much smaller image (170 MB, 8 MB as `.xz`) with no
desk in it: the drivers of disks and wired network cards, and the updater. Started, it takes the whole
disk it was written to, gets an address, finds the newest signed release of that channel on the relays
you name, writes it beside itself, checks every part, and restarts into the desk:

```sh
bin/kiln bootstrap --workspace --sd-image=boot.img --channel=NAME --owner=npub1... --relay=wss://relay.example
```

It trusts only the owners you name; they are in `CONFIG.TXT` on the disk, so another computer can change
them. Pull the power at any point and it goes on from there at the next start. A desk that does not get
through its first minute twice is given up, and the bootstrap waits for a newer build. It needs a wired
network (or a USB network adapter) with DHCP, and a disk of 1 GB; from 2 GB there is room for later systems.

**Wi-Fi.** The desk drives Intel's Centrino Advanced-N 6205 (2.4 GHz; open and WPA2 networks).
The card needs Intel's firmware, `iwlwifi-6000g2a-6.ucode` from linux-firmware, which is not in
the image: put it on the card as `WIFI.BIN`, build with `--wifi-firmware=FILE`, or copy it to
`/firmware/` on the data volume. Then pick a network under **Network** in the root menu. Networks
joined there are remembered (as a key for that network, not the password). The cable is used while
one is in; Wi-Fi takes over when it is pulled out.

**Every pea, pushed to Blossom.** `kiln peas --each` builds one pea per repository, each in
its own writer (`--jobs=N` at once) so a failure doesn't stop the rest, and uploads them to a Blossom server signed with a
nostr key file (a hex secret key, mode 600):

```sh
bin/kiln peas --each --out=~/peas \
  --blossom=http://SERVER:PORT --key=~/.glass/blossom-publisher  SYSTEM...
```

Each pea carries two layers: one for every 32-bit image and one for every 64-bit one (x86-64
and AArch64; hosted, Windows, bare and this desk). `--kinds=x64` makes the 64-bit one alone.

Name every system of the set in one run. A repository can be several peas (`cl-transport`,
`cl-transport+2`), divided by what else is in the run, so peas of different runs can carry one
name and hold different systems.

It prints `made` and `FAILED` lists at the end; uploads are logged in `OUT/blossom.log`.
The pea writers are built once per modus commit and cached under `$KILN_STATE/peas/`.

**Using it from any other image.** The run also writes `peas.set`, a list of its peas with what
each needs and its hash, puts it on the server and prints its SHA-256. That one hash vouches for
the whole set, so neither the server nor the network has to be trusted:

```lisp
(load "modus/lib/pea.lisp") (load "modus/lib/pea-net.lisp")
(pea-get "quri" :server "http://SERVER:PORT" :set "<sha256>")
```

or name them once in `MODUS_PEA_SERVER` and `MODUS_PEA_SET`. It installs `quri` and what it needs,
on a hosted modus or a bare one with its network up.

**Hosting the server.** beacon serves Blossom (BUD-01/02) next to its relay:

```sh
beacon --host ADDR --port 7777 --dir ~/blossom/relay/ --blobs ~/blossom/blobs/ \
  --blob-max-mb 64 [--blob-pubkeys HEX,...]
```

`--blob-pubkeys` limits uploads to those keys. Blobs are stored as `BLOBS/<sha256>` with an
append-only `index.txt`.

**Using it from the desk.** Name the server in the desk's settings:

```lisp
:blossom ((:name "My Blobs" :url "http://SERVER:PORT" :pubkeys ("<publisher hex>")))
```

Then Startup's "Look for peas" (or `(pea-available)` and `(pea-get "NAME")` at the REPL) lists
what the server has and installs a pea with its dependencies. Only blobs uploaded by the listed keys
are offered. No server is built in: nothing is fetched until you name one.

## Where things live

```
the workspace        every repo, side by side (kiln build, kiln sync); KILN_ROOT
~/.kiln/             the core (one per SBCL version), sessions/, the .config
~/.kiln/boot-N.lisp  what kiln local generated for display N, and session-N.log
~/.glass/run/        the socket files (glass's runtime directory)
```

The desktop is glass's window manager, started by vessel's
[`src/wm-desktop.lisp`](https://github.com/modus-lisp/vessel/blob/main/src/wm-desktop.lisp)
(shared by `kiln local`'s boot file and `kiln bundle`'s launcher, `serve-desktop.lisp`).
The core holds only *loaded systems*, so a start is a load of things already there.

## Honest limits

- **Not everything here is pure Lisp.** The modus-lisp stack is; a few third-party
  systems (chipz, jzon, hunchentoot) come from Quicklisp, and the window is SDL's.
  The bootstrap story is about cairn and the org's own code.
- **The voice and the ear are silent by default.**
  [chord](https://github.com/modus-lisp/chord) (TTS) and
  [stave](https://github.com/modus-lisp/stave) (a streaming Zipformer
  recognizer) are cloned and built, but their model files are not in any repo.
  `kiln speech` fetches them, or point `--voice` / `--ears` at your own. A silent
  desktop is a working desktop — the code is written to adapt, not to fail.
- **There is no isolation.** `kiln local` is your user: the terminal is a shell as you.
- **`kiln build` needs the network**, and reaches two places: GitHub and Quicklisp.
- **VNC is open by default.** glass accepts any password unless
  `~/.glass-vnc-pass` exists. `kiln local` binds `127.0.0.1`; before `--expose`,
  put a password in that file.
- **`kiln lock` refreshes; it does not discover.** The repo list comes from
  `repos.lock`, not from the org listing, so a new repo is a deliberate one-line
  addition rather than something that appears overnight.

## Eventually

The point of this workspace is a Lisp machine on its own hardware —
[modus](https://github.com/modus-lisp/modus) is a bare-metal Lisp OS that boots
into a REPL with no operating system under it, and `glass/fb` is written to drop
onto it directly. kiln is the interim: the same desktop, on somebody else's
kernel, one command away.

MIT. Research / educational; **not audited**.
