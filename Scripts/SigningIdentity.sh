#!/bin/sh
# Create a self-signed code signing identity in the login keychain.
# macOS ties privacy permissions to the certificate, so keep using the same one.
#   sh Scripts/SigningIdentity.sh preview
#   sh Scripts/SigningIdentity.sh release <backup.p12>
set -eu
umask 077

record=$(dirname "$0")/ReleaseCertificate.txt
kind=${1:-}
backup=${2:-}
case "$kind" in
    preview) name="Sketto Preview Signing" ;;
    release)
        name="Sketto Release Signing"
        [ -n "$backup" ] || { echo "Choose where to keep the encrypted backup: $0 release <backup.p12>" >&2; exit 2; }
        [ ! -e "$record" ] || {
            echo "A release certificate is already recorded in $record." >&2
            echo "Restore it by opening its .p12 backup in Keychain Access. A new one would break updates and permissions for everyone." >&2
            exit 1
        }
        [ ! -e "$backup" ] || { echo "$backup already exists." >&2; exit 1; }
        ;;
    *) echo "Usage: $0 preview | release <backup.p12>" >&2; exit 2 ;;
esac

keychain=$(security login-keychain | sed 's/^ *"//; s/"$//')
if security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
    echo "$name already exists. Keep it: replacing it resets permissions." >&2
    exit 1
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/sketto-signing.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cat > "$work/request.cnf" <<CONFIG
[req]
distinguished_name = subject
x509_extensions = extensions
prompt = no
[subject]
CN = $name
[extensions]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONFIG
/usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 7300 -config "$work/request.cnf" \
    -keyout "$work/key.pem" -out "$work/certificate.pem" 2>/dev/null

if [ "$kind" = release ]; then
    echo "Choose a password for the encrypted backup. Store it separately from the file."
    /usr/bin/openssl pkcs12 -export -name "$name" -inkey "$work/key.pem" -in "$work/certificate.pem" -out "$work/backup.p12"
    mv -n "$work/backup.p12" "$backup"
fi

# The transfer password protects a file that only exists inside the private folder above.
transfer=$(/usr/bin/openssl rand -hex 24)
/usr/bin/openssl pkcs12 -export -name "$name" -inkey "$work/key.pem" -in "$work/certificate.pem" \
    -out "$work/transfer.p12" -passout "pass:$transfer"
security import "$work/transfer.p12" -k "$keychain" -P "$transfer" -T /usr/bin/codesign >/dev/null

hash=$(/usr/bin/openssl x509 -in "$work/certificate.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')
echo "Created $name"
echo "Certificate: $hash"
if [ "$kind" = release ]; then
    printf '%s\n' "$hash" > "$record"
    echo "Commit $record. It contains only the public fingerprint."
fi
