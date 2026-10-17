#!/usr/bin/env python3
"""Minimal replacement for AOSP 4.4's DumpPublicKey.java.

Recovery reads /res/keys, a text file produced by `java -jar dumpkey.jar`.
This tree has no JDK (installing one needs root), but the format is simple
enough to reproduce exactly, so a recovery-only build stays self-contained.

Emits, for each 2048-bit RSA certificate:

    [v<N> ]{<nwords>,0x<N0inv>,{<modulus LE 32-bit words>},{<R^2 LE words>}}

where N0inv = 2^32 - (N^-1 mod 2^32) and R = 2^2048.

Usage: dumpkey.py cert1.x509.pem [cert2.x509.pem ...]
"""

import re
import subprocess
import sys

B = 1 << 32


def cert_info(pem):
    text = subprocess.check_output(
        ["openssl", "x509", "-in", pem, "-noout", "-text"],
        stderr=subprocess.DEVNULL).decode()
    modulus = subprocess.check_output(
        ["openssl", "x509", "-in", pem, "-noout", "-modulus"],
        stderr=subprocess.DEVNULL).decode().strip()

    if not modulus.startswith("Modulus="):
        raise SystemExit("%s: cannot read modulus" % pem)
    n = int(modulus.split("=", 1)[1], 16)

    m = re.search(r"Public-Key:\s*\((\d+) bit\)", text)
    bits = int(m.group(1)) if m else n.bit_length()

    m = re.search(r"Exponent:\s*(\d+)", text)
    if not m:
        raise SystemExit("%s: cannot read public exponent" % pem)
    e = int(m.group(1))

    m = re.search(r"Signature Algorithm:\s*(\S+)", text)
    sig = m.group(1) if m else ""

    return n, e, bits, sig


def key_version(e, sig):
    use_sha256 = "sha256" in sig.lower()
    if e == 3:
        return 3 if use_sha256 else 1
    if e == 65537:
        return 4 if use_sha256 else 2
    raise SystemExit("unsupported public exponent %d" % e)


def format_key(pem):
    n, e, bits, sig = cert_info(pem)
    if bits != 2048:
        raise SystemExit("%s: modulus must be 2048 bits, got %d" % (pem, bits))

    version = key_version(e, sig)
    nwords = bits // 32

    n0inv = (B - pow(n % B, -1, B)) & 0xffffffff
    rr = (1 << (2 * bits)) % n

    def words(value):
        out = []
        for _ in range(nwords):
            out.append(value % B)
            value //= B
        return out

    prefix = "v%d " % version if version > 1 else ""
    return "%s{%d,0x%x,{%s},{%s}}" % (
        prefix, nwords, n0inv,
        ",".join(str(w) for w in words(n)),
        ",".join(str(w) for w in words(rr)))


def main():
    if len(sys.argv) < 2:
        print("usage: dumpkey.py cert.x509.pem ...", file=sys.stderr)
        return 1
    print(",".join(format_key(p) for p in sys.argv[1:]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
