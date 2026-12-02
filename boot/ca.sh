# ca.sh — the CA bundle a network fetch in `kiln build' should trust (seed.sh sources it).
#
# KILN_EXTRA_CA=PATH, a PEM file of CAs to trust beyond the public roots, for a network
# that intercepts TLS: a fetch then trusts the public roots PLUS its certificates; without
# it, the public roots alone.  clone-org.lisp reads the same variable for the clones, so
# one setting covers every fetch.  Nothing here writes into the system bundle.
#
#     . boot/ca.sh && export CURL_CA_BUNDLE="$(kiln_ca)" && curl ... && rm -f /tmp/kiln-ca.pem
#
# CURL_CA_BUNDLE rather than --cacert, so every curl trusts the same bundle.
#
# KILN_EXTRA_CA_SECRET, if set, wins: t/extra-ca-trust.sh points it at its fixtures.
#
# The public roots are wherever this system keeps them: Debian's path, or
# /etc/ssl/cert.pem on a Mac.
kiln_system_ca() {
  for f in /etc/ssl/certs/ca-certificates.crt /etc/ssl/cert.pem /etc/pki/tls/certs/ca-bundle.crt; do
    [ -s "$f" ] && { echo "$f"; return; }
  done
  echo "kiln: no system CA bundle found" >&2
  return 1
}

kiln_ca() {
  secret=${KILN_EXTRA_CA_SECRET:-${KILN_EXTRA_CA:-}}
  system=$(kiln_system_ca) || return 1
  if [ -s "$secret" ]; then
    cat "$system" "$secret" > /tmp/kiln-ca.pem
    echo /tmp/kiln-ca.pem
  else
    echo "$system"
  fi
}
