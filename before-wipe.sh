#!/usr/bin/env bash
# List what erasing this disk would destroy. Changes nothing, backs up nothing.
#   ./before-wipe.sh [BUNDLE]     exits 1 while anything is at risk
set -uo pipefail
cd "$(dirname "$(readlink -f "$0")")" || exit
export LC_ALL=C
risk=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
section() { printf '\n== %s\n' "$1"; }

# The two slow scans run side by side. Hidden folders hold apps' own repos, except ~/.t3.
find ~ -xdev \( -name node_modules -o -name target -o -path "$HOME/.[!t]*" -o -path "$HOME/.t[!3]*" \) -prune -o \
    -name .git -print0 2>/dev/null | xargs -0 -P 8 -I{} sh -c '
    repo=${1%/.git}; g() { git -C "$repo" "$@" 2>/dev/null; }
    g rev-parse --git-dir >/dev/null || exit 0
    dirty=$(g status --porcelain | wc -l)
    if [ -z "$(g remote)" ]; then what="NO REMOTE"
    else ahead=$(g log --oneline --branches --not --remotes | wc -l); stash=$(g stash list | wc -l)
        [ "$ahead$stash" = 00 ] || what="$ahead unpushed commits, $stash stashes"
    fi
    [ "$dirty" = 0 ] || what="${what:+$what, }$dirty uncommitted files"
    [ -z "${what-}" ] || printf "%s: %s\n" "$repo" "$what"' _ {} | sort > "$tmp/repos" &
find ~ -xdev -mindepth 1 -maxdepth 1 -print0 | xargs -0 -P 4 -n 1 du -xsh 2>/dev/null | sort -rh | head -15 > "$tmp/sizes" &
wait

section "Git repos with work that exists only on this disk"
report=$(< "$tmp/repos")
if [[ -n $report ]]; then
    printf '%s\n' "$report"
    printf '%s repos: %s without a remote, %s with unpushed commits or stashes\n' "$(wc -l <<< "$report")" \
        "$(grep -c 'NO REMOTE' <<< "$report")" "$(grep -c 'unpushed' <<< "$report")"
    risk=1
fi

section "Largest folders in your home (none of this is restored)"
cat "$tmp/sizes"

section "Other data outside your home"
for d in /var/lib/libvirt/images /opt/lampp/var/mysql /var/lib/mysql /var/www /srv; do
    [[ -d $d ]] || continue
    size=$(du -sh "$d" 2>/dev/null | cut -f1)
    echo "${size:-?}  $d$([[ -r $d ]] || echo '  (needs root to look inside)')"
done

section "This repo"
newest=$(stat -c %Y packages/native.txt 2>/dev/null || echo 0)
days=$((($(date +%s) - newest) / 86400))
if ((days > 7)); then echo "captured $days days ago, run ./capture.sh"; risk=1; else echo "captured $days days ago"; fi
new=$(comm -13 <(sort -u packages/*.txt) <(pacman -Qqe | sort) | grep -vxE 'circle-to-search-git|lm-studio-bin' | tr '\n' ' ')
[[ -z $new ]] || { echo "installed since the capture: $new"; risk=1; }
if [[ -z $(git remote 2>/dev/null) ]]; then echo "NOT PUSHED anywhere: wiping would delete the installer itself"; risk=1; fi

section "Private bundle"
if [[ -n ${1-} && -f $1 ]]; then
    echo "$1, written $(stat -c %y "$1" | cut -c1-16)"
    if [[ $(stat -c %d "$1") == "$(stat -c %d ~)" ]]; then echo "but it is on the disk you'd erase"; risk=1; fi
else
    echo "none given. Create one with: ./capture.sh --private /path/to/usb-stick"
    risk=1
fi

echo
if ((risk)); then echo "NOT safe to wipe yet."; else echo "Nothing found at risk apart from the folders listed above."; fi
exit $risk
