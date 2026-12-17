# v1 字段与验证建议

所有字符串均须为单行纯文本，至少含一个非空白字符。禁止换行、制表符和控制字符。长度按 Unicode 标量计数，补充平面的字符算一个标量，组合附加符分别计数。生成端也应对扩展字段遵守文本规则。宿主忽略额外字段，`items` 内的 `type` 必须是下表四种之一。

## 顶层字段

| 字段 | 必填 | 规则 |
| --- | --- | --- |
| `version` | 是 | 数值 `1`。 |
| `title` | 是 | 1–40 个标量。 |
| `icon` | 否 | 1–32 个标量。已知值为 `cloud`、`check`、`bell`、`terminal`、`calendar`、`bolt`、`server`。未知值回退为默认图标。 |
| `updatedAt` | 是 | RFC 3339 时间戳，最多比当前时间晚 5 分钟。 |
| `expiresAt` | 日快照必填 | RFC 3339 时间戳。提供时必须晚于 `updatedAt`。日快照按业务时区设置下一次日切时刻，例如北京时间次日 `00:00:00+08:00`。 |
| `summary` | 是 | 对象。`text` 为 1–80 个标量，`tone` 必填。 |
| `items` | 是 | 数组，0–8 项。 |

`tone` 可取 `ok`、`warning`、`error`、`neutral`。

## `items` 组件

| `type` | 必填字段 | 可选字段 |
| --- | --- | --- |
| `row` | `label` 为 1–40 个标量，`value` 为 1–80 个标量。 | `tone` |
| `text` | `text` 为 1–160 个标量。 | |
| `progress` | `label` 为 1–40 个标量。`value` 和 `max` 为有限数值，`max > 0` 且 `0 ≤ value ≤ max`。 | `unit` 为 1–8 个标量。 |
| `calendar` | `label` 为 1–40 个标量。`days` 恰含 7 天，按日期连续升序。每天须有 `date`（`YYYY-MM-DD`）、`tone` 和 `text`（1–40 个标量）。 | |

## 生成端校验

1. 先检查文件为 `.json` 普通文件并拒绝符号链接。按最终 UTF-8 文件的字节数检查 65,536 字节上限，再解析标准 JSON。拒绝非法 Unicode（包括未配对代理项）和非有限数值。使用浮点解析时，也要检查指数溢出产生的无穷值。
2. 用 [schema.json](schema.json) 校验结构、字段范围和格式。日历日期需开启 `date` 格式检查，以拒绝不存在的日期。`minLength`、`maxLength` 和正则用于检查字符串长度和单行文本。[JSON Schema 2020-12 验证规范](https://json-schema.org/draft/2020-12/json-schema-validation)
3. 解析时间戳中的真实日期和偏移，再按时间点比较。时间必须包含大写 `T`、时分秒及大写 `Z` 或 `±HH:mm`，允许小数秒，例如 `2026-01-02T08:00:00.125+08:00`。生成端可直接使用普通秒值。v1 时间戳不超过 64 个字符，秒值范围为 00–59。检查 `updatedAt` 的未来偏差和 `expiresAt` 的先后顺序。日快照另查对应时区的次日午夜，可按生成任务的类型启用这条规则。[RFC 3339 §5.6–5.7](https://www.rfc-editor.org/rfc/rfc3339.html#section-5.6)
4. 检查 `progress.value ≤ progress.max`，并用日历日期运算验证 `days` 中每个日期比前一个晚一天。遇到月底、年末和闰日也按这条规则处理。已过期的快照可以通过数据校验，展示时按过期状态处理。

## 本地验证示例

在本目录使用已安装 `jsonschema` 的 Python 环境运行。示例可附带上一步生成的两个 JSON 路径。时间比较、文件绑定和其他运行时规则仍按上节检查。[python-jsonschema 验证接口](https://python-jsonschema.readthedocs.io/en/stable/validate/)

```sh
python3 - examples/minimal.json <<'PY'
import json
import sys
from pathlib import Path

from jsonschema import Draft202012Validator

schema = json.loads(Path("schema.json").read_text(encoding="utf-8"))
Draft202012Validator.check_schema(schema)
validator = Draft202012Validator(schema, format_checker=Draft202012Validator.FORMAT_CHECKER)
for name in sys.argv[1:]:
    data = Path(name).read_bytes()
    if len(data) > 65_536:
        raise ValueError(f"{name} 超过 65,536 字节")
    validator.validate(json.loads(data.decode("utf-8")))
    print(f"{name} 通过 Schema 检查")
PY
```
