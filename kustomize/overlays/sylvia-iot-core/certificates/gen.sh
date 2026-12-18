#!/bin/sh
# Generate the demo CA and the server certificate for kustomize, systemd and scripts. The CA key is not kept.
# ca-certificates.crt is a public root bundle with the demo CA as its last certificate.
set -e
cd "$(dirname "$0")"
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout ca.key -out sylvia-iot-ca.crt \
    -subj "/O=Sylvia-IoT/CN=Sylvia-IoT Demo CA" \
    -addext "basicConstraints=critical,CA:TRUE" \
    -addext "keyUsage=critical,keyCertSign,cRLSign"
openssl req -newkey rsa:2048 -nodes -keyout sylvia-iot.key -out server.csr \
    -subj "/O=Sylvia-IoT/CN=sylvia-iot"
cat > server.ext <<EXT
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:localhost,DNS:sylvia-iot,DNS:sylvia-iot.internal,DNS:*.sylvia-iot.internal,DNS:sylvia-iot.woofdogtw.github.io,IP:127.0.0.1,IP:::1
EXT
openssl x509 -req -in server.csr -CA sylvia-iot-ca.crt -CAkey ca.key -CAcreateserial -days 3650 \
    -extfile server.ext -out sylvia-iot.crt
chmod 644 sylvia-iot.key
N=$(grep -c 'BEGIN CERTIFICATE' ca-certificates.crt)
awk -v n="$N" '/BEGIN CERTIFICATE/ { i++ } i < n' ca-certificates.crt > roots.tmp
cat roots.tmp sylvia-iot-ca.crt > ca-certificates.crt
rm -f ca.key sylvia-iot-ca.srl server.csr server.ext roots.tmp
cp ca-certificates.crt sylvia-iot-ca.crt sylvia-iot.crt sylvia-iot.key ../../../../systemd/certificates/
cp sylvia-iot-ca.crt sylvia-iot.crt sylvia-iot.key ../../../../scripts/certificates/
