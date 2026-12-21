// [INPUT] ego 通过原生通信发送配置标识和候选组名摘要。
// [OUTPUT] 每项是否仍有同名组，或无法核对。单次响应后退出。
// [POS] macOS 本机核对入口。浏览器、配置目录和扩展来源在安装时固定。
// [PROTOCOL] 不接收路径、命令或网址，不输出组名、成员、凭据或数据库内容。
#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonDigest.h>
#include <libproc.h>
#include "records.hpp"

using namespace air;
static NSString *digest(Bytes bytes) {
    NSString *s = [[NSString alloc] initWithBytes:bytes.data() length:bytes.size()
                                        encoding:NSUTF8StringEncoding];
    require(s != nil, "format");
    s = [[[s precomposedStringWithCompatibilityMapping]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    if ([s hasPrefix:@"www."]) s = [s substringFromIndex:4];
    NSData *data = [s dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, static_cast<CC_LONG>(data.length), hash);
    char hex[sizeof(hash) * 2];
    constexpr char alphabet[] = "0123456789abcdef";
    size_t i = 0;
    for (auto b : hash) { hex[i++] = alphabet[b >> 4]; hex[i++] = alphabet[b & 15]; }
    return [[NSString alloc] initWithBytes:hex length:i encoding:NSASCIIStringEncoding];
}

static NSDictionary *check(NSDictionary *msg) {
    NSString *pair = msg[@"profile"];
    NSArray *checks = msg[@"checks"];
    require([@1 isEqual:msg[@"v"]] && [pair isKindOfClass:NSString.class] &&
            [[NSUUID alloc] initWithUUIDString:pair] && [checks isKindOfClass:NSArray.class] &&
            checks.count <= 128, "request");
    NSMutableSet *wanted = [NSMutableSet set];
    for (NSArray *names in checks) {
        require([names isKindOfClass:NSArray.class] && names.count >= 1 && names.count <= 3, "request");
        for (NSString *name in names) {
            require([name isKindOfClass:NSString.class] && name.length == 64 &&
                    [name rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:
                         @"0123456789abcdef"].invertedSet].location == NSNotFound, "request");
            [wanted addObject:name];
        }
    }

    const fs::path profile(AIR_PROFILE_PATH);
    inspect(profile / "Local Extension Settings" / AIR_EXTENSION_ID, [&](auto &db, auto &ro) {
        std::string value;
        require(db.Get(ro, "air.savedCheck.profile", &value).ok() &&
                value == std::string("\"") + pair.UTF8String + "\"", "profile");
    });
    NSMutableSet *found = [NSMutableSet set];
    inspect(profile / "Sync Data" / "LevelDB", [&](auto &db, auto &ro) {
        auto it = std::unique_ptr<leveldb::Iterator>(db.NewIterator(ro));
        bool initialized = false;
        for (it->SeekToFirst(); it->Valid(); it->Next()) {
            Bytes key(it->key().data(), it->key().size());
            if (key.find("-dt-") != Bytes::npos) initialized = true;
            auto guid = groupRecordKey(key);
            if (!guid) continue;
            auto title = titleOf(Bytes(it->value().data(), it->value().size()), *guid);
            if (!title || title->empty()) continue;
            NSString *token = digest(*title);
            if ([wanted containsObject:token]) [found addObject:token];
        }
        require(initialized && it->status().ok());
    });
    NSMutableArray *matches = [NSMutableArray array];
    for (NSArray *names in checks) [matches addObject:@([found intersectsSet:[NSSet setWithArray:names]])];
    return @{@"v":@1, @"matches":matches};
}

int main(int argc, char **argv) {
    @autoreleasepool {
        char parent[PROC_PIDPATHINFO_MAXSIZE]{};
        if (argc < 2 || strcmp(argv[1], "chrome-extension://" AIR_EXTENSION_ID "/") ||
            !proc_pidpath(getppid(), parent, sizeof(parent)) || strcmp(parent, AIR_BROWSER_PATH)) return 1;
        alarm(5);
        uint32_t size = 0;
        if (fread(&size, sizeof(size), 1, stdin) != 1 || !size || size > 65536) return 1;
        NSMutableData *data = [NSMutableData dataWithLength:size];
        if (fread(data.mutableBytes, size, 1, stdin) != 1) return 1;
        NSDictionary *msg = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![msg isKindOfClass:NSDictionary.class]) return 1;
        NSDictionary *response;
        try { response = check(msg); }
        catch (...) { response = @{@"v":@1, @"unavailable":@YES}; }
        NSData *out = [NSJSONSerialization dataWithJSONObject:response options:0 error:nil];
        size = static_cast<uint32_t>(out.length);
        if (!size || fwrite(&size, sizeof(size), 1, stdout) != 1 ||
            fwrite(out.bytes, size, 1, stdout) != 1) return 1;
        return 0;
    }
}
