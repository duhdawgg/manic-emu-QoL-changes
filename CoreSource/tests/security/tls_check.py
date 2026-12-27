#!/usr/bin/env python3
"""In-game web requests (RetroAchievements: user name + token) must refuse a server whose certificate
doesn't check out. Builds RetroArch's real TLS code and its bundled mbedTLS exactly as griffin.c lists
them, with a test CA in place of cacert.h, and connects to a local server with good and bad certificates.
Needs: a C compiler and `pip install cryptography`. LIBRETRO=<folder> tests another copy."""
import datetime, ipaddress, os, re, shutil, ssl, subprocess, sys, tempfile, threading, socket
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, rsa
from cryptography.x509.oid import NameOID

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.environ.get("LIBRETRO") or os.path.join(HERE, "../../../Dependencies/Libretro")
LIB = os.path.abspath(LIB)
NOW = datetime.datetime.now(datetime.timezone.utc)
DAY = datetime.timedelta(days=1)
HOST = "retroachievements.org"
fail = 0

def check(ok, what):
    global fail
    print("ok  " if ok else "FAIL", what)
    fail |= not ok

def name(cn): return x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, cn)])

def make(cn, issuer=None, ca=False, start=NOW - DAY, end=NOW + 30 * DAY, rsa_key=False):
    key = rsa.generate_private_key(65537, 2048) if rsa_key else ec.generate_private_key(ec.SECP256R1())
    icert, ikey = issuer or (None, key)
    b = (x509.CertificateBuilder().subject_name(name(cn)).issuer_name(icert.subject if icert else name(cn))
         .public_key(key.public_key()).serial_number(x509.random_serial_number())
         .not_valid_before(start).not_valid_after(end)
         .add_extension(x509.BasicConstraints(ca=ca, path_length=None), critical=True))
    if not ca:
        b = b.add_extension(x509.SubjectAlternativeName([x509.DNSName(cn)]), critical=False)
    return b.sign(ikey, hashes.SHA256()), key

def pem(cert): return cert.public_bytes(serialization.Encoding.PEM).decode()

def serve(cert, key, folder):
    path = os.path.join(folder, "server.pem")
    with open(path, "w") as f:
        f.write(pem(cert) + key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                              serialization.NoEncryption()).decode())
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(path)
    s = socket.create_server(("127.0.0.1", 0))
    got = []
    def run():
        c, _ = s.accept()
        try:
            t = ctx.wrap_socket(c, server_side=True)
            got.append(t.recv(5))
            t.sendall(b"ok")
            t.unwrap()
        except (ssl.SSLError, OSError):
            pass
        finally:
            c.close()
            s.close()
    th = threading.Thread(target=run, daemon=True)
    th.start()
    return s.getsockname()[1], got, th

with tempfile.TemporaryDirectory() as tmp:
    ca = make("Manic Test CA", ca=True)
    # the real layout: libretro-common/net/net_socket_ssl_mbed.c next to its cacert.h
    os.makedirs(f"{tmp}/libretro-common/net")
    shutil.copy(f"{LIB}/libretro-common/net/net_socket_ssl_mbed.c", f"{tmp}/libretro-common/net")
    with open(f"{tmp}/libretro-common/net/cacert.h", "w") as f:
        f.write("static const char cacert_pem[] = {\n" + "".join(f'"{l}\\n"\n' for l in pem(ca[0]).split("\n")) + "};\n")
    griffin = open(f"{LIB}/griffin/griffin.c", encoding="utf-8", errors="replace").read()
    # griffin.c's Mbed TLS part, defines included
    block = re.findall(r'^#(?:include "\.\./deps/mbedtls/\w+\.c"|(?:define|undef) \w+(?: mbedtls_\w+)?)$', griffin, re.M)
    first = next(i for i, l in enumerate(block) if "deps/mbedtls/" in l)
    last = max(i for i, l in enumerate(block) if "deps/mbedtls/" in l)
    block = "\n".join(block[first:last + 1]).replace('"../deps', f'"{LIB}/deps') + "\n"
    with open(f"{tmp}/unity.c", "w") as f:
        f.write(block)
        f.write(f'#include "{tmp}/libretro-common/net/net_socket_ssl_mbed.c"\n')
    cc = os.environ.get("CC", "cc")
    subprocess.run([cc, "-O1", "-w", "-D_GNU_SOURCE", "-DHAVE_SSL", "-DHAVE_NETWORKING", "-DHAVE_BUILTINMBEDTLS", "-I", f"{LIB}/deps",
                    "-I", f"{LIB}/libretro-common/include", f"{tmp}/unity.c",
                    f"{HERE}/tls_client_test.c", "-o", f"{tmp}/client"], check=True)
    evil = make("Evil CA", ca=True)
    cases = [
        ("a good certificate connects", make(HOST, ca), True),
        ("a good RSA certificate connects", make(HOST, ca, rsa_key=True), True),
        ("a self-signed certificate is refused", make(HOST), False),
        ("a certificate from an unknown CA is refused", make(HOST, evil), False),
        ("another site's certificate is refused", make("example.com", ca), False),
        ("an expired certificate is refused", make(HOST, ca, start=NOW - 9 * DAY, end=NOW - 2 * DAY), False),
    ]
    for what, (cert, key), good in cases:
        port, got, th = serve(cert, key, tmp)
        code = subprocess.run([f"{tmp}/client", str(port), HOST], timeout=30).returncode
        th.join(5)
        check((code == 0) == good and (got == [b"token"]) == good, f"{what} (token sent: {'yes' if got == [b'token'] else 'no'})")

# the bundled CA list: readable, current, and with the big public CAs
text = open(f"{LIB}/libretro-common/net/cacert.h").read()
joined = "".join(m.encode().decode("unicode_escape") for m in re.findall(r'^"(.*)"$', text, re.M))
certs = [x509.load_pem_x509_certificate(c.encode()) for c in
         re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", joined, re.S)]
subjects = " ".join(c.subject.rfc4514_string() for c in certs)
expired = sum(c.not_valid_after_utc < NOW for c in certs)
check(len(certs) > 100 and expired <= 5, f"CA list: {len(certs)} certificates, {expired} expired")
for ca_name in ("ISRG Root X1", "ISRG Root X2", "GTS Root R1", "GTS Root R4", "DigiCert Global Root G2"):
    check(ca_name in subjects, f"CA list has {ca_name}")
# ...and mbedTLS itself can read every one of them
with tempfile.TemporaryDirectory() as tmp:
    with open(f"{tmp}/list.c", "w") as f:
        f.write(block)
        f.write(f"""#include "{LIB}/libretro-common/net/cacert.h"
#include <stdio.h>
int main(void) {{ mbedtls_x509_crt c; int r; mbedtls_x509_crt_init(&c);
  r = mbedtls_x509_crt_parse(&c, (const unsigned char*)cacert_pem, sizeof(cacert_pem)); printf("%d", r); return 0; }}""")
    subprocess.run([cc, "-w", "-D_GNU_SOURCE", "-I", f"{LIB}/deps",
                    "-I", f"{LIB}/libretro-common/include", f"{tmp}/list.c", "-o", f"{tmp}/list"], check=True)
    unread = int(subprocess.run([f"{tmp}/list"], capture_output=True, text=True).stdout)
    check(unread == 0, f"mbedTLS reads the whole CA list ({unread} it can't)")
version = re.search(r'MBEDTLS_VERSION_STRING\s+"([\d.]+)"', open(f"{LIB}/deps/mbedtls/mbedtls/version.h").read()).group(1)
check(tuple(map(int, version.split("."))) >= (2, 28, 10), f"Mbed TLS is {version} (2.28.10 or newer)")
sys.exit(fail)
