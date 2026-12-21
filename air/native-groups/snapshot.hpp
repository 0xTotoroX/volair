// [INPUT] 安装时绑定的本机 LevelDB 目录。
// [OUTPUT] 只在内存中打开的短期快照，异常时不返回结果。
// [POS] ego 分组核对工具的存储边界。
// [PROTOCOL] 不在原目录打开数据库、加锁、恢复或写文件。目录变化时放弃本轮。
#pragma once
#include <leveldb/db.h>
#include <leveldb/env.h>
#include <filesystem>
#include <fcntl.h>
#include <map>
#include <memory>
#include <stdexcept>
#include <string>
#include <sys/stat.h>
#include <unistd.h>

// Homebrew 的 LevelDB 静态库包含 memenv，实现头文件未随安装包分发。
namespace leveldb { Env* NewMemEnv(Env*); }

namespace air {
namespace fs = std::filesystem;
inline void require(bool ok, const char *reason = "snapshot") {
    if (!ok) throw std::runtime_error(reason);
}
using Stamp = std::tuple<dev_t, ino_t, off_t, time_t, long>;
inline Stamp stamp(const fs::path &file) {
    struct stat st{};
    require(lstat(file.c_str(), &st) == 0 && S_ISREG(st.st_mode) && st.st_uid == getuid());
    return {st.st_dev, st.st_ino, st.st_size, st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec};
}

inline auto files(const fs::path &dir) {
    require(fs::canonical(dir) == dir);
    std::map<std::string, Stamp> result;
    size_t bytes = 0;
    bool log = false;
    for (const auto &file : fs::directory_iterator(dir)) {
        const auto name = file.path().filename().string();
        if (name == "LOCK" || name == "LOG" || name == "LOG.old") continue;
        const auto ext = file.path().extension();
        require(name == "CURRENT" || name.starts_with("MANIFEST-") ||
                ext == ".log" || ext == ".ldb" || ext == ".sst");
        const auto info = stamp(file.path());
        bytes += std::get<2>(info);
        require(bytes <= (64u << 20) && result.size() < 512);
        log |= ext == ".log";
        result.emplace(name, info);
    }
    require(log && result.count("CURRENT"));
    return result;
}

// LevelDB 恢复时会忽略末尾未写完的日志。核对删除状态时不能把半条记录当作缺失。
inline void completeLog(std::string_view bytes) {
    bool fragmented = false;
    size_t pos = 0;
    while (pos < bytes.size()) {
        size_t block = 32768 - pos % 32768;
        if (block < 7) { pos += block; continue; }
        require(bytes.size() - pos >= 7);
        const auto *header = reinterpret_cast<const unsigned char *>(bytes.data() + pos);
        const size_t length = 7 + header[4] + header[5] * 256;
        require(length <= block && pos + length <= bytes.size());
        const auto type = header[6];
        require(fragmented ? (type == 3 || type == 4) : (type == 1 || type == 2));
        fragmented = type == 2 || type == 3;
        pos += length;
    }
    require(!fragmented);
}

template<class Read>
void inspect(const fs::path &dir, Read readDB) {
    const auto before = files(dir);
    std::unique_ptr<leveldb::Env> mem(leveldb::NewMemEnv(leveldb::Env::Default()));
    require(mem->CreateDir("/snapshot").ok());
    for (const auto &[name, info] : before) {
        std::string buffer(std::get<2>(info), '\0');
        int fd = open((dir / name).c_str(), O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
        require(fd >= 0);
        const auto n = read(fd, buffer.data(), buffer.size());
        close(fd);
        require(n == static_cast<ssize_t>(buffer.size()));
        if (name.ends_with(".log") || name.starts_with("MANIFEST-")) completeLog(buffer);
        require(leveldb::WriteStringToFile(mem.get(), buffer, "/snapshot/" + name).ok());
    }
    require(files(dir) == before);
    leveldb::Options options;
    options.env = mem.get();
    options.paranoid_checks = true;
    leveldb::DB *raw = nullptr;
    require(leveldb::DB::Open(options, "/snapshot", &raw).ok());
    std::unique_ptr<leveldb::DB> db(raw);
    leveldb::ReadOptions ro;
    ro.verify_checksums = true;
    readDB(*db, ro);
    require(files(dir) == before);
}
}  // namespace air
