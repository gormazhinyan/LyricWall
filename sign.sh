#!/bin/bash
APP="$1"
S="$HOME/Library/Application Support/LyricWall-signing"
KC="$S/signing.keychain-db"
if [ ! -f "$KC" ] || [ ! -f "$S/password" ]; then
  codesign --force --deep --sign - "$APP"; exit $?
fi
OLD=()
while IFS= read -r line; do
  line="${line#"${line%%[![:space:]]*}"}"; line="${line#\"}"; line="${line%\"}"
  [ -n "$line" ] && [ "$line" != "$KC" ] && OLD+=("$line")
done < <(security list-keychains -d user)
[ ${#OLD[@]} -gt 0 ] || { echo "Не прочитан список связок, подписываю временной"; codesign --force --deep --sign - "$APP"; exit $?; }
trap 'security list-keychains -d user -s "${OLD[@]}"' EXIT
security unlock-keychain -p "$(cat "$S/password")" "$KC"
security list-keychains -d user -s "${OLD[@]}" "$KC"
ID=$(security find-certificate -c "LyricWall Local Signing" -Z "$KC" | awk '/SHA-1/{print $3}')
codesign --force --deep --keychain "$KC" --sign "$ID" "$APP"
