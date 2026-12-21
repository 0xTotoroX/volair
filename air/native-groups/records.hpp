// [INPUT] 内存快照里的 saved_tab_group-dt- 记录。
// [OUTPUT] 仅向调用方提供组名，不解析成员的网址和标题。
// [POS] Chromium SavedTabGroupData → SavedTabGroupSpecifics → SavedTabGroup。
// [PROTOCOL] 只接受已核实的版本、实体和字段类型。未知格式不能视作空列表。
#pragma once
#include "snapshot.hpp"
#include <optional>
#include <string_view>

namespace air {
using Bytes = std::string_view;
// Chromium 同一配置可并存本机和账号存储。两边都要查，元数据不能当成存活的组。
inline std::optional<Bytes> groupRecordKey(Bytes key) {
    if (key.starts_with("A-")) key.remove_prefix(2);
    if (key.starts_with("shared_tab_group") && key.find("-dt-") != Bytes::npos)
        throw std::runtime_error("shared");
    if (!key.starts_with("saved_tab_group") || key.starts_with("saved_tab_group-md-") ||
        key == "saved_tab_group-GlobalMetadata") return std::nullopt;
    constexpr Bytes prefix = "saved_tab_group-dt-";
    require(key.starts_with(prefix), "format");
    return key.substr(prefix.size());
}

inline uint64_t varint(Bytes &bytes) {
    uint64_t value = 0;
    for (unsigned shift = 0; shift < 64; shift += 7) {
        require(!bytes.empty(), "format");
        const auto byte = static_cast<unsigned char>(bytes.front());
        bytes.remove_prefix(1);
        require(shift != 63 || byte <= 1, "format");
        value |= uint64_t(byte & 127) << shift;
        if (byte < 128) return value;
    }
    throw std::runtime_error("format");
}

// 只读 protobuf 消息的外层字段。记录的页面载荷直接跳过。
template<class Field>
void fields(Bytes bytes, Field field) {
    while (!bytes.empty()) {
        const uint64_t tag = varint(bytes);
        const auto number = tag >> 3;
        const auto wire = tag & 7;
        require(number > 0 && number < (1u << 29), "format");
        if (wire == 0) {
            field(number, wire, Bytes{}, varint(bytes));
            continue;
        }
        require(wire == 1 || wire == 2 || wire == 5, "format");
        const auto size = wire == 2 ? varint(bytes) : wire == 1 ? 8 : 4;
        require(size <= bytes.size(), "format");
        field(number, wire, bytes.substr(0, size), 0);
        bytes.remove_prefix(size);
    }
}

inline std::optional<Bytes> titleOf(Bytes data, Bytes key) {
    std::optional<Bytes> specifics, group, guid, title;
    bool tab = false, version = false;
    fields(data, [&](unsigned n, unsigned w, Bytes b, uint64_t value) {
        if (n == 1) {
            require(!version && w == 0 && value == 1, "format");
            version = true;
        } else if (n == 2) {
            require(!specifics && w == 2, "format");
            specifics = b;
        }
    });
    require(version && specifics, "format");
    fields(*specifics, [&](unsigned n, unsigned w, Bytes b, uint64_t value) {
        if (n == 1) { require(w == 2 && !guid, "format"); guid = b; }
        if (n == 4 || n == 5) {
            require(w == 2 && !tab && !group && !b.empty(), "format");
            if (n == 4) group = b; else tab = true;
        }
        if (n == 7) require(w == 0 && value <= 1, "format");
    });
    require(guid && *guid == key && key.size() == 36 && (group || tab), "format");
    if (tab) return std::nullopt;
    fields(*group, [&](unsigned n, unsigned w, Bytes b, uint64_t) {
        if (n == 2) { require(w == 2 && !title, "format"); title = b; }
    });
    return title.value_or(Bytes{});
}
}  // namespace air
