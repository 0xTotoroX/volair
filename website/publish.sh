#!/bin/bash
# [INPUT]: 已审核的本地 Git 修订、网站构建脚本与 GitHub CLI 登录。
# [OUTPUT]: 只含静态文件的 gh-pages 提交；启用 Pages 后由 GitHub 部署。
# [POS]: 官网单独发布入口，不公开修订所带的应用源码或标签。
# [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
set -euo pipefail

if [[ $# -ne 1 ]]; then
    printf 'Usage: bash website/publish.sh <reviewed-ref>\n' >&2
    exit 2
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
remote="$(git -C "$root" remote get-url --push origin)"
case "$remote" in
    git@github.com:0xTotoroX/volair.git | https://github.com/0xTotoroX/volair.git | https://github.com/0xTotoroX/volair) ;;
    *) printf 'Expected the official Volair origin.\n' >&2; exit 2 ;;
esac

revision="$(git -C "$root" rev-parse --verify --end-of-options "$1^{commit}")"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/source"
git -C "$root" archive "$revision" website Resources/Remote/RC003.png | tar -xf - -C "$scratch/source"
sh "$scratch/source/website/build.sh"

publish="$scratch/source/website/dist"
printf '%s\n' 'volair.0xtotoro.com' > "$publish/CNAME"
touch "$publish/.nojekyll"

git -C "$publish" init -q -b gh-pages
git -C "$publish" config user.name "$(git -C "$root" config --get user.name)"
git -C "$publish" config user.email "$(git -C "$root" config --get user.email)"
git -C "$publish" config --add credential.helper ''
git -C "$publish" config --add credential.helper '!gh auth git-credential'
git -C "$publish" remote add origin https://github.com/0xTotoroX/volair.git
if [[ -n "$(git -C "$publish" ls-remote --heads origin refs/heads/gh-pages)" ]]; then
    git -C "$publish" fetch --no-tags origin refs/heads/gh-pages
    git -C "$publish" reset --soft FETCH_HEAD
fi
git -C "$publish" add -A
if git -C "$publish" diff --cached --quiet; then
    printf 'The reviewed site matches gh-pages.\n'
    exit 0
fi
git -C "$publish" commit -qm "Publish website from $revision"
git -C "$publish" push origin HEAD:refs/heads/gh-pages
