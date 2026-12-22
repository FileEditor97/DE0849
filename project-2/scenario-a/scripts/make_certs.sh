#!/usr/bin/env bash
# Create the lab root CA and the nginx server certificate in secrets/tls/ (ignored by Git).
# Existing files are kept; delete the directory to issue new ones.
set -euo pipefail
cd "$(dirname "$0")/.."
D=secrets/tls
if [[ -f $D/ca.crt && -f $D/server.crt && -f $D/server.key ]]; then echo "Certificates already exist in $D"; exit 0; fi
umask 077
mkdir -p $D

openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 825 \
  -keyout $D/ca.key -out $D/ca.crt -subj "/O=DE0849/CN=Telecom Lab Root CA" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"

openssl req -newkey rsa:2048 -nodes -sha256 \
  -keyout $D/server.key -out $D/server.csr -subj "/O=DE0849/CN=telecom-lab.local"

printf '%s\n' \
  'basicConstraints=critical,CA:FALSE' \
  'keyUsage=critical,digitalSignature,keyEncipherment' \
  'extendedKeyUsage=serverAuth' \
  'subjectAltName=IP:10.20.6.20,DNS:telecom-lab.local,DNS:localhost' >$D/server.ext

openssl x509 -req -in $D/server.csr -CA $D/ca.crt -CAkey $D/ca.key -CAcreateserial \
  -sha256 -days 397 -out $D/server.crt -extfile $D/server.ext

rm -f $D/server.csr $D/server.ext $D/ca.srl
chmod 644 $D/ca.crt $D/server.crt
openssl verify -CAfile $D/ca.crt $D/server.crt
