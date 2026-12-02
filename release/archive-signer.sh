# SPDX-License-Identifier: GPL-2.0-or-later

archive_signer() {
    local selector=$1 primary
    if [[ $selector =~ ^[[:xdigit:]]{40}$ ]]; then
        primary=$(gpg --batch --with-colons --list-keys "$selector" |
            awk -F: '$1 == "fpr" && !found { print $10; found = 1 }') || return
        # A bare subkey fingerprint lets GnuPG prefer a newer signing subkey.
        if [[ $primary != "${selector^^}" ]]; then
            selector+='!'
        fi
    fi
    printf '%s\n' "$selector"
}
