#!/bin/bash
# [INPUT]: 当前 Mole 安装目录和用户选定的绝对项目路径。
# [OUTPUT]: 对所选目录执行 Mole 自身的非交互 purge，保留上游选择和删除检查。
# [POS]: 菜单栏内的项目范围仅对本次进程有效；不写 Mole 的 purge_paths。
set -euo pipefail
vorsmate_dry_run=${MOLE_DRY_RUN:-0}
mole_root=$1
shift
[[ $# -gt 0 ]] || exit 64
vorsmate_roots=("$@")
for root in "${vorsmate_roots[@]}"; do
    [[ "$root" == /* && "$root" != / && "$root" != "$HOME" && -d "$root" && ! -L "$root" ]] || exit 66
    [[ "$root" != *$'\n'* && "$root" != *$'\r'* ]] || exit 66
    [[ "$(cd -P "$root" && pwd -P)" == "$root" ]] || exit 66
done

# 先限定来源及启动方式。若上游不再支持载入模块，停在实际清理之前。
driver="$mole_root/bin/purge.sh"
shared="$mole_root/lib/clean/purge_shared.sh"
[[ -r "$shared" && -r "$driver" ]] || exit 69
grep -Fq 'MOLE_SKIP_MAIN' "$driver" || exit 69
source "$shared"
declare -F mole_purge_read_paths_config >/dev/null || exit 69
mole_purge_read_paths_config() { printf '%s\n' "${vorsmate_roots[@]}"; }
readonly -f mole_purge_read_paths_config
readonly -a vorsmate_roots

export MOLE_SKIP_MAIN=1
export MOLE_DRY_RUN=1
set -- --help
source "$driver"
declare -F main >/dev/null || exit 69
[[ ${#PURGE_SEARCH_PATHS[@]} -eq ${#vorsmate_roots[@]} ]] || exit 69
for i in "${!vorsmate_roots[@]}"; do
    [[ "${PURGE_SEARCH_PATHS[i]}" == "${vorsmate_roots[i]}" ]] || exit 69
done
readonly -a PURGE_SEARCH_PATHS
unset MOLE_SKIP_MAIN MOLE_DRY_RUN
if [[ "$vorsmate_dry_run" == 1 ]]; then
    main --dry-run
else
    main --yes
fi
