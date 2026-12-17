#!/usr/bin/env python3
"""将包含四种组件的虚构日快照原子写入本地 JSON 文件。"""

import argparse
import json
import os
import stat
import tempfile
from datetime import datetime, time, timedelta, timezone
from pathlib import Path


BEIJING = timezone(timedelta(hours=8))
MAX_BYTES = 65_536


def sample_snapshot(now):
    today = now.astimezone(BEIJING).date()
    tomorrow = today + timedelta(days=1)
    expires_at = datetime.combine(tomorrow, time.min, tzinfo=BEIJING)
    days = [
        {
            "date": (today - timedelta(days=days_ago)).isoformat(),
            "tone": "neutral" if days_ago else "ok",
            "text": "示例记录",
        }
        for days_ago in range(6, -1, -1)
    ]
    return {
        "version": 1,
        "title": "演示日快照",
        "icon": "calendar",
        "updatedAt": now.strftime("%Y-%m-%dT%H:%M:%SZ"),
        "expiresAt": expires_at.isoformat(timespec="seconds"),
        "summary": {"text": "内容为虚构示例，日期随运行时间生成", "tone": "neutral"},
        "items": [
            {"type": "row", "label": "示例检查", "value": "已完成", "tone": "ok"},
            {"type": "text", "text": "这是一条示例说明。"},
            {"type": "progress", "label": "示例进度", "value": 3, "max": 10, "unit": "项"},
            {"type": "calendar", "label": "示例近七天", "days": days},
        ],
    }


def write_atomically(path, snapshot):
    if not path.name.endswith(".json"):
        raise ValueError("目标文件名必须以 .json 结尾")
    try:
        mode = path.lstat().st_mode
    except FileNotFoundError:
        pass
    else:
        if not stat.S_ISREG(mode):
            raise ValueError("目标必须是普通文件（拒绝符号链接）")

    serialized = json.dumps(snapshot, ensure_ascii=False, allow_nan=False, indent=2)
    payload = (serialized + "\n").encode("utf-8")
    if len(payload) > MAX_BYTES:
        raise ValueError("JSON 超过 65,536 字节")

    temporary_path = None
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".widget-", delete=False) as file:
            temporary_path = Path(file.name)
            file.write(payload)
            file.flush()
            os.fsync(file.fileno())
        os.replace(temporary_path, path)
    finally:
        if temporary_path is not None:
            temporary_path.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="位于已有目录内的 .json 输出路径")
    args = parser.parse_args()
    try:
        write_atomically(args.output, sample_snapshot(datetime.now(timezone.utc)))
    except (OSError, ValueError) as error:
        parser.exit(1, f"写入失败（{error}）\n")


if __name__ == "__main__":
    main()
