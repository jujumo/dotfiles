#!/bin/sh
# Unlock the encrypted dotfiles on this machine.
#
#   unlock.sh                 ask for the password, once per machine, and
#                             install the key in ~/.config/chezmoi/key.txt
#   DOTFILES_PASSWORD_FILE=<file> unlock.sh
#                             same without prompting: the password is the first
#                             line of <file>
#   unlock.sh --set-password  (re)protect this machine's key with a password,
#                             into key.txt.age, to be committed
#
# The repo is public: key.txt.age can be attacked offline, so the password must
# be long (5+ random words). Changing it does not invalidate older commits.
set -u
cd "$(dirname "$0")" || exit 1
KEY="$HOME/.config/chezmoi/key.txt"
CHEZMOI="${CHEZMOI:-$(command -v chezmoi || echo "$HOME/.local/bin/chezmoi")}"
umask 077

case "${1:-}" in
  --set-password)
    [ -r "$KEY" ] || { echo "no key in $KEY: run unlock.sh first" >&2; exit 1; }
    trap 'rm -f key.txt.age.new' EXIT
    "$CHEZMOI" age encrypt --passphrase --output key.txt.age.new "$KEY" && [ -s key.txt.age.new ] || exit 1
    chmod 644 key.txt.age.new && mv -f key.txt.age.new key.txt.age || exit 1
    echo "key.txt.age written: commit it"
    ;;
  '')
    if [ -s "$KEY" ]; then echo "already unlocked"; exit 0; fi
    if [ ! -s key.txt.age ]; then echo "no key.txt.age in the repo: nothing to unlock"; exit 0; fi
    password_file="${DOTFILES_PASSWORD_FILE:-}"
    if [ -n "$password_file" ] && [ ! -r "$password_file" ]; then
      echo "still locked: cannot read $password_file" >&2; exit 1
    fi
    if [ -z "$password_file" ] && { [ -n "${UNATTENDED:-}" ] || ! (: </dev/tty) 2>/dev/null; }; then
      echo "locked (no password: set DOTFILES_PASSWORD_FILE): encrypted files are skipped"; exit 0
    fi
    mkdir -p "$(dirname "$KEY")"
    trap 'rm -f "$KEY.new"' EXIT
    if [ -n "$password_file" ]; then
      # --no-tty: chezmoi reads the password from stdin. The extra newline is for
      # a file that does not end with one.
      { head -n 1 "$password_file"; echo; } |
        "$CHEZMOI" --no-tty age decrypt --passphrase --output "$KEY.new" key.txt.age >/dev/null
    else
      "$CHEZMOI" age decrypt --passphrase --output "$KEY.new" key.txt.age
    fi
    [ -s "$KEY.new" ] && mv -f "$KEY.new" "$KEY" || { echo "still locked: encrypted files are skipped" >&2; exit 1; }
    echo "unlocked"
    ;;
  *) echo "usage: $0 [--set-password]" >&2; exit 2 ;;
esac
