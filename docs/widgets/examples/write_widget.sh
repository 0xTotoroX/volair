#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    printf '用法：%s 输出文件.json\n' "$0" >&2
    exit 2
fi

case $1 in
    /*) output=$1 ;;
    *) output=./$1 ;;
esac
case $output in
    *.json) ;;
    *) printf '目标文件名必须以 .json 结尾\n' >&2; exit 2 ;;
esac
if [ -L "$output" ] || { [ -e "$output" ] && [ ! -f "$output" ]; }; then
    printf '目标必须是普通文件（拒绝符号链接）\n' >&2
    exit 1
fi

directory=$(dirname "$output")
updated_at=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
temporary=$(mktemp "$directory/.widget-XXXXXXXX")
trap 'rm -f "$temporary"' 0
trap 'exit 1' HUP INT TERM

cat > "$temporary" <<EOF
{
  "version": 1,
  "title": "演示状态",
  "updatedAt": "$updated_at",
  "summary": {"text": "这是 Shell 生成的示例数据", "tone": "neutral"},
  "items": [{"type": "row", "label": "示例检查", "value": "已完成", "tone": "ok"}]
}
EOF

mv -f "$temporary" "$output"
