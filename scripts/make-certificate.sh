#!/bin/zsh
# Makes the certificate that releases of Domo are signed with, once.
#
#   scripts/make-certificate.sh folder [owner/repository]
#
# macOS then takes each version for the same app, and permissions like
# Accessibility stay. It goes into the login keychain, and as a file with a
# password into the folder: keep that, nothing else can sign updates. The
# password is in the login keychain too, as "Domo Release certificate".
#
# With a repository, its environment "release" gets both as secrets.
set -euo pipefail
name="Domo Release"
note="$name certificate"
folder=${1:?Which folder?}
repository=${2:-}
file=$folder/Domo-Release.p12
keychain=$(security login-keychain | sed -E 's/^ *"(.*)"$/\1/')
umask 077
if [[ ! -e $file ]]; then
  if security find-identity -p codesigning "$keychain" | grep -q "\"$name\""; then
    echo "There is one already, but its file isn't in $folder." >&2
    exit 1
  fi
  mkdir -p "$folder"
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  cat > "$work/about.cnf" <<END
[req]
distinguished_name = name
x509_extensions = use
prompt = no
[name]
CN = $name
[use]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
END
  /usr/bin/openssl req -x509 -newkey rsa:3072 -sha256 -days 7300 -nodes -config "$work/about.cnf" \
    -keyout "$work/key.pem" -out "$work/certificate.pem" 2>/dev/null
  password=$(/usr/bin/openssl rand -hex 24)
  /usr/bin/openssl pkcs12 -export -name "$name" -inkey "$work/key.pem" -in "$work/certificate.pem" \
    -out "$work/both.p12" -passout "pass:$password"
  security add-generic-password -U -a "$USER" -s "$note" -w "$password" "$keychain"
  security import "$work/both.p12" -k "$keychain" -f pkcs12 -P "$password" -x -T /usr/bin/codesign >/dev/null
  mv "$work/both.p12" "$file"
  echo "Made \"$name\", for twenty years: $file"
fi
if [[ -n $repository ]]; then
  base64 -i "$file" | gh secret set SIGNING_CERTIFICATE --env release --repo "$repository"
  security find-generic-password -a "$USER" -s "$note" -w "$keychain" | tr -d '\n' | gh secret set SIGNING_PASSWORD --env release --repo "$repository"
fi
