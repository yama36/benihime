#!/bin/zsh -f
# Invoked once with administrator authentication for install/remove. This
# script is never authorized by sudoers and is never called by the running app.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
export LC_ALL=C
umask 077
helper=/Library/PrivilegedHelperTools/benihime-pmset
rule=/private/etc/sudoers.d/benihime

fail() { print -ru2 -- "$1"; exit 1; }

digest() {
    local sha
    sha="$(/usr/bin/shasum -a 256 < "$1")"
    print -r -- "${sha%% *}"
}

render_rule() {
    local owner_id="$1" hash="$2"
    [[ "$owner_id" == <1-> && "$hash" =~ '^[0-9a-f]{64}$' ]] || fail "Invalid UID or digest"
    print -r -- "# benihime uid=$owner_id"
    print -r -- "#$owner_id ALL=(root) NOPASSWD: NOSETENV: sha256:$hash $helper on, sha256:$hash $helper off"
}

# Nonprivileged inspection of the exact rule before prompting for a password.
if [[ ${1:-} == --print-rule && $# == 3 ]]; then
    render_rule "$2" "$3"
    exit 0
fi
[[ $EUID == 0 && ${SUDO_UID:-} == <1-> ]] || fail "Run scripts/install.sh or scripts/uninstall.sh as your login user."
[[ ( $# == 3 && $1 == install ) || ( $# == 1 && $1 == remove ) ]] || fail "Invalid operation"

secure_directory() {
    local directory="$1" mode
    [[ ! -L "$directory" ]] || fail "Refusing a symbolic link: $directory"
    if [[ ! -e "$directory" ]]; then
        [[ "$1" == "${helper:h}" || "$1" == "${rule:h}" ]] || fail "Missing directory: $directory"
        /usr/bin/install -d -o root -g wheel -m 0755 "$directory"
    fi
    [[ -d "$directory" && "$(/usr/bin/stat -f %u "$directory")" == 0 ]] || fail "Unsafe directory: $directory"
    mode="$(/usr/bin/stat -f %Lp "$directory")"
    (( (8#$mode & 8#22) == 0 )) || fail "Writable directory: $directory"
}

cd /
for folder in /Library /private /private/etc "${helper:h}" "${rule:h}"; do
    secure_directory "$folder"
done
for file in "$helper" "$rule"; do
    [[ ! -L "$file" ]] || fail "Refusing a symbolic link: $file"
done

stage="$(/usr/bin/mktemp -d /private/var/tmp/benihime.XXXXXXXX)"
changed=0
existing=0
cleanup() {
    set +e
    if (( changed )); then
        if (( existing )); then
            /usr/bin/install -S -o root -g wheel -m 0755 "$stage/old-helper" "$helper" &&
            /usr/bin/install -S -o root -g wheel -m 0440 "$stage/old-rule" "$rule" ||
                print -ru2 -- "Restore failed. Check $helper and $rule."
        else
            /bin/rm -f "$rule" "$helper"
        fi
    fi
    /bin/rm -rf "$stage"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

if [[ -e "$rule" || -e "$helper" ]]; then
    [[ -f "$helper" && -f "$rule" &&
       "$(/usr/bin/stat -f '%u:%g:%Lp' "$helper")" == 0:0:755 &&
       "$(/usr/bin/stat -f '%u:%g:%Lp' "$rule")" == 0:0:440 ]] ||
        fail "Unexpected helper or sudoers file. Aborting without changing either."
    render_rule "$SUDO_UID" "$(digest "$helper")" > "$stage/expected"
    /usr/bin/cmp -s "$stage/expected" "$rule" ||
        fail "Existing rule belongs to another user, or the helper changed. Aborting."
    /bin/cp "$helper" "$stage/old-helper"
    /bin/cp "$rule" "$stage/old-rule"
    existing=1
fi

case "$1" in
    install)
        [[ "$2" == /* && -f "$2" && ! -L "$2" ]] || fail "Invalid helper source"
        /usr/bin/install -o root -g wheel -m 0755 "$2" "$stage/new-helper"
        /usr/bin/codesign --verify --strict "$stage/new-helper"
        hash="$(digest "$stage/new-helper")"
        [[ "$hash" == "$3" ]] || fail "Helper changed during installation"
        render_rule "$SUDO_UID" "$hash" > "$stage/new-rule"
        /usr/sbin/visudo -cf "$stage/new-rule"
        changed=1
        /usr/bin/install -S -o root -g wheel -m 0755 "$stage/new-helper" "$helper"
        /usr/bin/install -S -o root -g wheel -m 0440 "$stage/new-rule" "$rule"
        ;;
    remove)
        (( existing )) || exit 0
        changed=1
        /bin/rm -f "$rule" "$helper"
        ;;
esac
/usr/sbin/visudo -c -q
changed=0
