#!/bin/sh
# seed.sh — the one non-Lisp step: fetch cairn and its dependency closure.
#
# cairn is a git implementation in Common Lisp, and it is what clones the other
# 33 repos (see clone-org.lisp).  But cairn has to arrive somehow, and it cannot
# clone itself, so exactly six repos are seeded here as plain tarballs:
#
#     cairn -> seal, conch, cram, natrium
#     cl-transport, for a build behind an HTTPS_PROXY (see clone-org.lisp)
#
# That closure has no third-party dependencies at all — no Quicklisp, no FFI,
# nothing outside SBCL's own sb-bsd-sockets/sb-posix/sb-thread.  Everything after this
# point travels over cairn's own smart-HTTP client on seal's TLS.
#
# Commits come from repos.lock, so the seed is pinned exactly like the rest.
set -eu

# Every fetch here trusts the system bundle, plus --extra-ca when the build was
# given one.  See ca.sh for why this is a CURL_CA_BUNDLE and not a --cacert.
. "$(dirname "$0")/ca.sh"
export CURL_CA_BUNDLE="$(kiln_ca)"

ORG=${MODUS_ORG:-modus-lisp}
DEST=${KILN_SEED:-/opt/kiln-seed}
LOCK=${KILN_LOCK:-/kiln/repos.lock}
# cl-transport rides along for HTTPS_PROXY: it is how cairn's clones reach a proxy that
# tunnels with CONNECT, and it needs nothing beyond SBCL, so it seeds like the rest.
SEED="cairn seal conch cram natrium cl-transport"

mkdir -p "$DEST"

# WHEN THE FETCH FAILS, SAY WHAT IT USUALLY MEANS.  This is the first step of `kiln build'
# that needs the network, so no route out fails HERE, as `curl: (6) Could not resolve host'
# -- which sends people after DNS when the network is often simply not there.  One probe,
# on the failure path only, tells the two apart.
net_help() {
  echo "seed: this machine cannot reach GitHub." >&2
  echo "seed:   Behind a proxy?  HTTPS_PROXY=http://host:port bin/kiln build" >&2
  echo "seed:   On a network that intercepts TLS?  The CA in a PEM: KILN_EXTRA_CA=/path/ca.pem" >&2
}

for repo in $SEED; do
  commit=$(awk -v r="$repo" '$1 == r { print $3 }' "$LOCK")
  [ -n "$commit" ] || { echo "seed: $repo not in $LOCK" >&2; exit 1; }

  echo "seed: $repo @ ${commit%"${commit#????????}"}"
  # TO A FILE, NOT DOWN A PIPE.  `curl | tar' reports TAR's status and not curl's, so a
  # fetch that failed is announced by whatever tar makes of an empty stream — which on
  # GNU tar is an error and on bsdtar is silence and a zero exit.  The build then walks
  # on to the mv below and fails there instead, about a missing directory.  Two lines and
  # a temp file buy an exact answer to "did the download work", which is the question the
  # whole of the diagnosis below hangs off.
  tmp="$DEST/.$repo.tar.gz"
  if ! curl -fsSL -o "$tmp" "https://codeload.github.com/$ORG/$repo/tar.gz/$commit"; then
    rm -f "$tmp"
    # One probe, only now that something has already gone wrong, to answer the question
    # curl's own message gets wrong: is this DNS, or is there no route at all?
    if curl -fsS --max-time 10 -o /dev/null -I "https://codeload.github.com/" 2>/dev/null
    then echo "seed: could not fetch $repo, though the network is reachable." >&2
    else net_help
    fi
    exit 1
  fi
  # --no-same-owner: the tarball's uid/gid are meaningless here.
  tar -xzf "$tmp" -C "$DEST" --no-same-owner
  rm -f "$tmp"
  # codeload names the directory <repo>-<commit>; ASDF wants it at <repo>.
  rm -rf "$DEST/$repo"
  mv "$DEST/$repo-$commit" "$DEST/$repo"
done

rm -f /tmp/kiln-ca.pem
echo "seed: cairn closure in $DEST (discarded once cairn has cloned the org)"
