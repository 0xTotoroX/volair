#!/usr/bin/env python3
# [INPUT]: 明确指定或默认的 SayAll RC003 配置及目标路径。
# [OUTPUT]: 支持的按键、方案和手势转换为 Vorsmate 键位文件。
# [POS]: 显式使用的迁移工具，通过同一写入锁保留现有键位。
# [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
"""Copy the selected SayAll RC003 key settings into a standalone Vorsmate profile."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import plistlib
import tempfile

KEYS = ("power", "up", "left", "ok", "right", "down", "back", "home",
        "menu", "tv", "volume_up", "volume_down")
GESTURES = {"singleClick": "single", "doubleClick": "double", "longPress": "long"}
ACTIONS = {"disabled": "none", "volumeUp": "volumeUp", "volumeDown": "volumeDown",
           "volumeMute": "mute", "playPause": "playPause", "previousCommandLeft": "previousTrack",
           "nextCommandRight": "nextTrack"}
DICTATION_SHORTCUT = {"kind": "shortcut", "keyCode": 9, "label": "V", "flags": 0xC0021}
KEYCODES = {"escape": (53, "Esc"), "returnKey": (36, "回车"), "deleteBackward": (51, "退格"),
            "arrowLeft": (123, "←"), "arrowRight": (124, "→"), "arrowUp": (126, "↑"), "arrowDown": (125, "↓")}


def convert_action(record, apps):
    name = record["action"]
    if name in ACTIONS:
        return {"kind": ACTIONS[name]}
    if name in KEYCODES:
        code, label = KEYCODES[name]
        return {"kind": "shortcut", "keyCode": code, "label": label, "flags": 0}
    if name == "customShortcut":
        shortcut = record["shortcut"]
        return {"kind": "shortcut", "keyCode": shortcut["keyCode"], "label": shortcut["keyLabel"],
                "flags": shortcut["modifierFlagsRawValue"]}
    if name == "openCustomApplication":
        app = apps[record["applicationProfileID"]]
        if app.get("focusStrategy", "none") != "none":
            raise ValueError("此应用启动动作带有尚不支持的聚焦操作")
        return {"kind": "openApplication", "bundleID": app["bundleIdentifier"],
                "path": app["applicationPath"], "label": app["displayName"]}
    raise ValueError(f"尚未支持的动作 {name}")


def convert(data):
    def unpack(key, default):
        return json.loads(data[key]) if key in data else default

    selected = data["selectedRemoteProfileID"]
    device = next(p for p in unpack("remoteDeviceProfiles", []) if p["id"] == selected)
    if device["model"] != "rc003":
        raise ValueError("所选设备不是 RC003")
    mappings = device["mappings"]
    apps = {a["id"]: a for a in unpack("customApplicationProfiles", [])}
    timing = mappings["interactionSettings"]
    modes = timing.get("modes", {})
    if any(key not in KEYS or mode not in ("once", "repeatSingle", "repeatLong") for key, mode in modes.items()):
        raise ValueError("此配置使用了暂不支持的持续按下方向键模式")
    if data.get("voiceKeyMode") != "fn" or data.get("voiceFnTapModeEnabled"):
        raise ValueError("该设备的长按模式或语音键设置与目前支持的配置不同")
    bindings = {}
    for key in dict.fromkeys((*KEYS, *mappings["buttonBindings"])):
        single = {"action": mappings["buttonBindings"][key], "shortcut": mappings["buttonShortcuts"].get(key),
                  "applicationProfileID": mappings["buttonApplicationProfileIDs"].get(key)}
        gestures = {"singleClick": single, **mappings["secondaryButtonBindings"].get(key, {})}
        for item in unpack("unifiedBaseBindings", []):
            if item.get("remoteProfileID") == selected and item["button"] == key:
                gestures[item["trigger"]] = item["configured"]
        binding = {slot: {"kind": "none"} for slot in GESTURES.values()}
        for trigger, record in gestures.items():
            binding[GESTURES[trigger]] = convert_action(record, apps)
        binding["rapid"] = mappings["buttonRapidPressEnabled"].get(key, False)
        if modes.get(key, "once") != "once":
            binding["hold"] = modes[key]
        bindings[key] = binding
    # The user explicitly replaced this one gesture with the tested dictation toggle.
    bindings["ok"]["single"] = DICTATION_SHORTCUT.copy()
    version = 2 if any("hold" in binding for binding in bindings.values()) else 1
    return {"version": version, "buttons": bindings, "voiceFn": True,
            "doubleMilliseconds": timing["doubleClickMilliseconds"], "longMilliseconds": timing["longPressMilliseconds"]}


def write_profile(profile, target, *, automatic):
    if automatic:
        base = target
        if base.with_name("buttons-v3.json").exists():
            raise ValueError("目标已有键位配置。请用 --output 选择新文件，不会替换已有编辑。")
        advanced = base.with_name("buttons-v2.json")
        target = advanced if advanced.exists() or profile["version"] == 2 else base
        if profile["version"] == 2 and base.exists() and not advanced.exists():
            raise ValueError("目标已有键位配置。请用 --output 选择新文件，不会替换已有编辑。")
    if target.exists():
        existing = json.loads(target.read_bytes())
        # Compare the old named preset without rewriting the user's file.
        if isinstance(existing, dict) and isinstance(existing.get("buttons"), dict):
            ok = existing["buttons"].get("ok")
            if isinstance(ok, dict) and ok.get("single") == {"kind": "typeless"}:
                ok["single"] = DICTATION_SHORTCUT
        if existing != profile:
            raise ValueError("目标已有不同配置。请用 --output 选择另一个文件，不会覆盖已有编辑。")
    else:
        with tempfile.NamedTemporaryFile(dir=target.parent, mode="w", encoding="utf8", delete=False) as file:
            temp = Path(file.name)
            try:
                json.dump(profile, file, ensure_ascii=False, indent=2, sort_keys=True)
                file.write("\n")
                file.flush()
                os.fsync(file.fileno())
                os.link(temp, target)
            finally:
                temp.unlink(missing_ok=True)
    return target


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=Path.home() / "Library/Preferences/com.hd838a.RemoteMic.plist")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    profile = convert(plistlib.loads(args.source.read_bytes()))
    target = args.output or Path.home() / "Library/Application Support/VorsmateRemote/buttons.json"
    target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    # Coordinate with the editor across both buttons.json and its v2 sibling.
    directory = os.open(target.parent, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(directory, fcntl.LOCK_EX)
        output = write_profile(profile, target, automatic=args.output is None)
    except ValueError as error:
        parser.error(str(error))
    finally:
        os.close(directory)
    print(f"已核对 12 个普通键、语音键和各键手势。配置位置 {output}")


if __name__ == "__main__":
    main()
