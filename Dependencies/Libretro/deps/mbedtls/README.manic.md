Mbed TLS 2.28.10 (https://github.com/Mbed-TLS/mbedtls, tag v2.28.10), used for RetroArch's own web requests.
Replaces 2.5.1 (June 2017). Only the files `griffin/griffin.c` compiles are here. The one changed file is
`mbedtls/config.h`: options the app doesn't use are commented out (server side, DTLS, TLS 1.0/1.1, PSK, PSA,
renegotiation, old ciphers, self tests). 2.28 is the last 2.x series and is no longer updated by its authors.
