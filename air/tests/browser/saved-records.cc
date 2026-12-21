// [INPUT] 合成的保存记录、日志和独立临时目录。
// [OUTPUT] 确认已有组能被识别，缺失、损坏或写入中的内容不会当成空列表。
// [POS] macOS 只读核对的格式和快照测试。
// [PROTOCOL] 只能新建合成库，禁止传入用户的数据库。
#include "../../native-groups/records.hpp"
#include <cassert>
#include <fstream>
#include <iostream>

using namespace air;
using std::string;
template<class Action> static void rejects(Action action) {
    try { action(); } catch (const std::runtime_error &) { return; }
    assert(false && "accepted ambiguous data");
}
static string field(int number, const string &bytes) {
    assert(bytes.size() < 128);
    return string{char(number * 8 + 2), char(bytes.size())} + bytes;
}
int main() {
    const string id = "34041bdd-8461-4691-81bb-e63986570e68";
    const string key = "saved_tab_group-dt-" + id;
    assert(groupRecordKey(key) == id && groupRecordKey("A-" + key) == id);
    assert(!groupRecordKey("saved_tab_group-md-" + id));
    assert(!groupRecordKey("A-saved_tab_group-GlobalMetadata"));
    rejects([] { groupRecordKey("saved_tab_group-v2-dt-x"); });
    rejects([] { groupRecordKey("A-shared_tab_group_data-dt-x"); });

    const string group = field(4, field(2, "示例日报"));
    const auto record = [&](const string &entity) {
        return "\x08\x01" + field(2, field(1,id) + entity);
    };
    const string value = record(group);
    assert(titleOf(value,id) == "示例日报");
    assert(!titleOf(record(field(5,field(1,id))),id));
    rejects([&] { titleOf(record(group + group),id); });
    rejects([&] { titleOf(record(group + "\x38\x02"),id); });
    rejects([&] { titleOf(value,"mismatched"); });
    rejects([&] { titleOf(string(13,char(0xff)),id); });
    for (size_t n=0; n<value.size(); ++n)
        rejects([&] { titleOf(Bytes(value).substr(0,n),id); });

    string name = (fs::temp_directory_path() / "air-records-XXXXXX").string();
    require(mkdtemp(name.data()) != nullptr);
    const auto dir = fs::canonical(name);
    try {
        leveldb::Options options;
        options.create_if_missing = options.error_if_exists = true;
        leveldb::DB *raw = nullptr;
        require(leveldb::DB::Open(options,dir.string(),&raw).ok());
        std::unique_ptr<leveldb::DB> db(raw);
        require(db->Put({},key,value).ok());
        auto read = [&](auto &copy, auto &ro) {
            string data;
            require(copy.Get(ro,key,&data).ok() && data == value);
        };
        const auto before = files(dir);
        inspect(dir,read);
        assert(before == files(dir));
        rejects([&] {
            inspect(dir,[&](auto &, auto &) { require(db->Delete({},key).ok()); });
        });
        db.reset();
        fs::path log;
        for (auto &entry : fs::directory_iterator(dir))
            if (entry.path().extension()==".log") log=entry.path();
        require(!log.empty() && fs::file_size(log)>8);
        auto accept = [](auto &, auto &) {};
        inspect(dir,accept);
        fs::resize_file(log,fs::file_size(log)-1);
        rejects([&] { inspect(dir,accept); });
        fs::remove(log);
        rejects([&] { inspect(dir,accept); });
    } catch (...) { fs::remove_all(dir); throw; }
    fs::remove_all(dir);
    std::cout << "通过 · 本机与账号组、错误格式、快照竞争、缺失与不完整日志\n";
}
