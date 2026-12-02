// SPDX-License-Identifier: MIT
// Adapted from CloudRedirect; see ../LICENSE.
#include "steam760_cleanup.h"
#include "json.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <map>
#include <limits>
#include <stdexcept>
#include <string>
#include <unordered_set>
#include <vector>

namespace {

using namespace Steam760Cleanup;
int checks = 0;

void Check(bool condition, const char* message) {
    ++checks;
    if (!condition) {
        std::fprintf(stderr, "FAILED: %s\n", message);
        std::exit(1);
    }
}

struct MockStorage final : Storage {
    std::vector<File> files;
    std::vector<std::string> attempts;
    std::unordered_set<std::string> rejected;
    std::unordered_set<std::string> throwingDeletes;
    Quota quota{100000, 60000, true, true};
    bool listFails = false;
    bool quotaFails = false;
    std::map<std::string, std::vector<uint8_t>> content;
    std::vector<std::string> writes;
    uint32_t accountId = 123;
    bool writeFails = false;
    bool readFails = false;
    bool corruptRead = false;
    int listCalls = 0;

    uint32_t AccountId() const override { return accountId; }
    bool FileExists(const std::string& name) override { return content.contains(name); }
    bool ReadFile(const std::string& name, std::vector<uint8_t>& out) override {
        if (readFails || !content.contains(name)) return false;
        out = content[name];
        if (corruptRead) out.push_back(0xff);
        return true;
    }
    bool WriteFile(const std::string& name, const std::vector<uint8_t>& data) override {
        writes.push_back(name);
        if (writeFails) return false;
        content[name] = data;
        return true;
    }

    bool GetQuota(Quota& out) override {
        out = quota;
        return !quotaFails;
    }

    bool List(std::vector<File>& out) override {
        ++listCalls;
        out = files; // A failure may leave partial-looking output.
        return !listFails;
    }

    bool DeleteFile(const std::string& name) override {
        attempts.push_back(name);
        if (throwingDeletes.contains(name))
            throw std::runtime_error("cloud_request_timeout");
        if (rejected.contains(name)) return false;
        const auto it = std::find_if(files.begin(), files.end(),
            [&](const File& file) { return file.name == name; });
        const bool hadContent = content.erase(name) != 0;
        if (it == files.end()) return hadContent;
        files.erase(it); // Every success immediately shifts native indices.
        return true;
    }
};

Request RequestFrom(std::string_view text) {
    Request request;
    std::string error;
    Check(ParseRequest(text, request, error), "valid request parses");
    Check(error.empty(), "successful parse clears error");
    return request;
}

void ManagerAccountBinding() {
    for (const auto text : {
            R"({"operation":"delete","account_id":123,"files":["st/12/slot.sav"]})",
            R"({"operation":"clear-game","account_id":123,"game_app_id":12})",
            R"({"operation":"clear-all","account_id":123})"}) {
        MockStorage switched;
        switched.accountId = 124;
        switched.files = {{"st/12/slot.sav", 4, 1, true}};
        switched.content["st/12/slot.sav"] = {1, 2, 3, 4};
        const auto request = RequestFrom(text);
        Check(request.accountId == 123, "manager mutation retains the expected account");
        const auto result = Json::Parse(Execute(switched, request));
        Check(!result["ok"].boolean() && result["error"].str() == "account_mismatch",
              "manager mutation rejects an account switched after inventory refresh");
        Check(switched.listCalls == 0 && switched.attempts.empty() &&
              switched.files.size() == 1 && switched.content["st/12/slot.sav"].size() == 4,
              "account mismatch prevents inventory and deletion calls");
    }
}

void StrictRequests() {
    const auto request = RequestFrom(
        R"({"operation":"delete","account_id":123,"files":["st/12/存档 1.sav","\uD83D\uDE80"]})");
    Check(request.operation == Operation::DeleteFiles &&
          request.files == std::vector<std::string>{
              "st/12/存档 1.sav", "\xf0\x9f\x9a\x80"},
          "UTF-8 and paired Unicode escapes retain exact names");

    const auto escaped = RequestFrom(
        R"({"operation":"delete","account_id":123,"files":["a\b\f\n\r\t\\\"\/"]})");
    Check(escaped.files[0] == std::string("a\b\f\n\r\t\\\"/"),
          "JSON escapes decode without legacy b/f corruption");

    const std::string invalid[] = {
        "", "{}", "[]", "null", "true",
        R"({"operation":"unknown"})",
        R"({"operation":"list"} trailing)",
        R"({"operation":"list")",
        R"({"operation" "list"})",
        R"({"operation":"list",})",
        R"({"operation":"list","operation":"clear-all"})",
        R"({"operation":"list","\u006fperation":"clear-all"})",
        R"({"operation":"list","unexpected":true})",
        R"({"operation":"list","account_id":123})",
        R"({"operation":"quota","account_id":123})",
        R"({"operation":"delete","files":["st/12/slot.sav"]})",
        R"({"operation":"clear-game","game_app_id":12})",
        R"({"operation":"clear-all"})",
        R"({"operation":"delete","account_id":0,"files":["st/12/slot.sav"]})",
        R"({"operation":"clear-game","account_id":"123","game_app_id":12})",
        R"({"operation":"clear-all","account_id":4294967296})",
        R"({"operation":"delete","account_id":123,"account_id":124,"files":["st/12/slot.sav"]})",
        R"({"operation":"delete","account_id":123,"files":[]})",
        R"({"operation":"delete","account_id":123,"files":[""]})",
        R"({"operation":"delete","account_id":123,"files":["a\u0000b"]})",
        R"({"operation":"delete","account_id":123,"files":["a",]})",
        R"({"operation":"delete","account_id":123,"files":[1]})",
        R"({"operation":"delete","account_id":123,"files":["a"],"files":["b"]})",
        R"({"operation":"delete","account_id":123,"files":["\uD800"]})",
        R"({"operation":"delete","account_id":123,"files":["\uDC00"]})",
        R"({"operation":"delete","account_id":123,"files":["\uD800\u1234"]})",
        R"({"operation":"delete","account_id":123,"files":["\q"]})",
        R"({"operation":"delete","account_id":123,"files":["\uZZZZ"]})",
        R"({"operation":"clear-game","account_id":123})",
        R"({"operation":"clear-game","account_id":123,"game_app_id":0})",
        R"({"operation":"clear-game","account_id":123,"game_app_id":760})",
        R"({"operation":"clear-game","account_id":123,"game_app_id":-1})",
        R"({"operation":"clear-game","account_id":123,"game_app_id":4294967296})",
        R"({"operation":"clear-game","account_id":123,"game_app_id":1.5})",
        R"({"operation":"clear-game","account_id":123,"game_app_id":1e2})",
        R"({"operation":"clear-game","account_id":123,"game_app_id":012})",
        R"({"operation":"clear-game","account_id":123,"game_app_id":"12"})",
        R"({"operation":"list","game_app_id":12,"game_app_id":13})",
        R"({"operation":"clear-all","account_id":123,"game_app_id":12})",
        R"({"operation":"quota","files":["a"]})",
        R"({"operation":"list","files":["a"]})",
        R"({"operation":"storage-write","path":"123/0/stats.json"})",
        R"({"operation":"storage-read","path":"123/0/stats.json","local_file":"relative.bin"})",
        R"({"operation":"storage-list","path":"../123/"})",
        R"({"operation":"storage-list","path":"123//0/"})",
        R"({"operation":"storage-read","path":"123/game/stats.json","local_file":"D:/payload.bin"})",
        R"({"operation":"storage-exists","path":"123/0/../stats.json"})",
        R"({"operation":"storage-exists","path":"123/0/stats.json","files":["x"]})",
        R"({"operation":"storage-list","path":"","account_id":123})",
        R"({"operation":"file-read","account_id":123,"name":"st/12/slot.sav"})",
        R"({"operation":"file-write","account_id":123,"name":"st/12/slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12/slot.sav","local_file":"D:/payload.bin"})",
        R"({"operation":"file-delete","name":"st/12/slot.sav"})",
        R"({"operation":"file-delete","account_id":0,"name":"st/12/slot.sav"})",
        R"({"operation":"file-delete","account_id":-1,"name":"st/12/slot.sav"})",
        R"({"operation":"file-delete","account_id":4294967296,"name":"st/12/slot.sav"})",
        R"({"operation":"file-delete","account_id":"123","name":"st/12/slot.sav"})",
        R"({"operation":"file-delete","account_id":123.5,"name":"st/12/slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"account_id":124,"name":"st/12/slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12/slot.sav","name":"st/123/slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12/slot.sav","path":"123/12/slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12/slot.sav","files":["st/12/slot.sav"]})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12/slot.sav","game_app_id":12})",
        R"({"operation":"file-read","account_id":123,"name":"st/12/slot.sav","local_file":"relative.bin"})",
        R"({"operation":"file-delete","account_id":123,"name":""})",
        R"({"operation":"file-delete","account_id":123,"name":"/st/12/slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/0/slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/760/slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/012/slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/4294967296/slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12/"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12//slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12/../123/slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12/./slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12/sub\\slot.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12/a:b.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12/a\u0000b.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"st/12/a\nb.sav"})",
        R"({"operation":"file-delete","account_id":123,"name":"cr/123/0/stats.json"})",
        R"({"operation":"file-delete","account_id":123,"name":"screenshots/image.jpg"})",
        R"({"operation":"list","path":"123/0/"})",
        R"({"operation":"delete","account_id":123,"files":["a"],"game_app_id":12})",
        std::string("{\"operation\":\"delete\",\"account_id\":123,\"files\":[\"") +
            "\xc0\xaf" + "\"]}",
        std::string("{\"operation\":\"delete\",\"account_id\":123,\"files\":[\"") +
            "\xed\xa0\x80" + "\"]}",
        std::string("{\"operation\":\"delete\",\"account_id\":123,\"files\":[\"") +
            "\xf4\x90\x80\x80" + "\"]}",
        std::string("{\"operation\":\"delete\",\"account_id\":123,\"files\":[\"a") +
            '\0' + "b\"]}",
        std::string(MaxRequestBytes + 1, ' '),
    };

    for (const auto& text : invalid) {
        Request unchanged;
        unchanged.operation = Operation::ClearGame;
        unchanged.gameAppId = 123;
        unchanged.accountId = 456;
        unchanged.files = {"preserved"};
        std::string error;
        Check(!ParseRequest(text, unchanged, error), "invalid boundary request rejected");
        Check(!error.empty(), "invalid request has an error code");
        Check(unchanged.operation == Operation::ClearGame &&
              unchanged.gameAppId == 123 && unchanged.accountId == 456 &&
              unchanged.files[0] == "preserved",
              "failed parsing is atomic");
    }

    const auto maximum = RequestFrom(
        R"({"operation":"list","game_app_id":4294967295})");
    Check(maximum.gameAppId == std::numeric_limits<uint32_t>::max(),
          "full uint32 game ID accepted exactly");

    const auto reordered = RequestFrom(
        " \r\n {\"game_app_id\":12, \"operation\":\"list\"} \t");
    Check(reordered.gameAppId == 12 && reordered.operation == Operation::List,
          "field order and JSON whitespace do not alter the contract");
    const auto generic = RequestFrom(
        R"({"operation":"file-delete","account_id":4294967295,"name":"st/4294967295/存档 空格/slot.sav"})");
    Check(generic.operation == Operation::FileDelete &&
          generic.accountId == std::numeric_limits<uint32_t>::max() &&
          generic.name == "st/4294967295/存档 空格/slot.sav",
          "generic files preserve exact account, maximum app ID and Unicode path");
}

std::vector<File> MixedInventory() {
    return {
        {"st/12/存档 1.sav", 100, 1700000000, true},
        {"st/123/slot.sav", 200, 1700000001, true},
        {"st/012/slot.sav", 300, 1700000002, true},
        {"sta/12/stats.bin", 400, 1700000003, true},
        {"screenshots/image.jpg", 500, 1700000004, true},
        {"legacy-unscoped.sav", 600, 1700000005, false},
    };
}

void ListingAndNamespaceIsolation() {
    MockStorage storage;
    storage.files = MixedInventory();
    const auto list = Json::Parse(Execute(storage, RequestFrom(
        R"({"operation":"list","game_app_id":12})")));
    Check(list["ok"].boolean() && list["files"].size() == 1,
          "game list filters exact st/id/ namespace");
    Check(list["files"][size_t{0}]["name"].str() == "st/12/存档 1.sav",
          "listing retains complete UTF-8 remote name");
    Check(list["inventory"].str() == "steam_known_files" &&
          list["app_id"].integer() == 760, "inventory scope is explicit");
    Check(list["account_id"].str() == "123",
          "inventory identifies the account bound by SteamUser");
    Check(storage.attempts.empty(), "listing never deletes");

    const auto cleared = Json::Parse(Execute(storage, RequestFrom(
        R"({"operation":"clear-game","account_id":123,"game_app_id":12})")));
    Check(cleared["ok"].boolean() && cleared["accepted"].integer() == 1 &&
          cleared["failed"].integer() == 0, "game clear reports accepted deletion");
    Check(storage.attempts == std::vector<std::string>{"st/12/存档 1.sav"} &&
          storage.files.size() == 5,
          "game clear leaves other IDs, stats, screenshots and legacy files");
}

void SnapshotAndPartialFailure() {
    MockStorage all;
    all.files = MixedInventory();
    const auto result = Json::Parse(Execute(all, RequestFrom(
        R"({"operation":"clear-all","account_id":123})")));
    Check(result["ok"].boolean() && result["accepted"].integer() == 6 &&
          all.files.empty() && all.attempts.size() == 6,
          "snapshot deletes all entries despite immediate index shifts");

    MockStorage partial;
    partial.files = {
        {"st/12/one.sav", 1, 1, true},
        {"st/12/two.sav", 2, 2, true},
        {"st/12/three.sav", 3, 3, true},
    };
    partial.rejected.insert("st/12/two.sav");
    const auto failed = Json::Parse(Execute(partial, RequestFrom(
        R"({"operation":"clear-game","account_id":123,"game_app_id":12})")));
    Check(!failed["ok"].boolean() && failed["accepted"].integer() == 2 &&
          failed["failed"].integer() == 1 &&
          failed["error"].str() == "delete_failed",
          "partial failures retain exact counts");
    Check(failed["results"].size() == 3 &&
          failed["results"][size_t{0}]["accepted"].boolean() &&
          !failed["results"][size_t{1}]["accepted"].boolean() &&
          failed["results"][size_t{2}]["accepted"].boolean(),
          "per-file results retain individual accept/reject outcomes");
    Check(partial.attempts.size() == 3 && partial.files.size() == 1 &&
          partial.files[0].name == "st/12/two.sav",
          "later files still attempted after one rejection");

    MockStorage interrupted;
    interrupted.files = {
        {"st/12/one.sav", 1, 1, true},
        {"st/12/two.sav", 2, 2, true},
        {"st/12/three.sav", 3, 3, true},
    };
    interrupted.throwingDeletes.insert("st/12/two.sav");
    const auto interruptedResult = Json::Parse(Execute(interrupted, RequestFrom(
        R"({"operation":"clear-game","account_id":123,"game_app_id":12})")));
    Check(!interruptedResult["ok"].boolean() &&
          interruptedResult["accepted"].integer() == 2 &&
          interruptedResult["failed"].integer() == 1 &&
          interruptedResult["error"].str() == "delete_failed",
          "remote delete exceptions preserve completed batch counts");
    Check(interruptedResult["results"].size() == 3 &&
          interruptedResult["results"][size_t{0}]["accepted"].boolean() &&
          !interruptedResult["results"][size_t{1}]["accepted"].boolean() &&
          interruptedResult["results"][size_t{2}]["accepted"].boolean(),
          "remote delete exceptions retain every individual result");
    Check(interrupted.attempts.size() == 3 && interrupted.files.size() == 1 &&
          interrupted.files[0].name == "st/12/two.sav",
          "later files still attempted after a remote delete exception");

    MockStorage selected;
    selected.files = MixedInventory();
    const auto direct = Json::Parse(Execute(selected, RequestFrom(
        R"({"operation":"delete","account_id":123,"files":["st/12/存档 1.sav"]})")));
    Check(direct["ok"].boolean() &&
          selected.attempts == std::vector<std::string>{"st/12/存档 1.sav"},
          "selected deletion forwards exact full Unicode name");
}

void EmptyAndFailures() {
    MockStorage empty;
    const auto listed = Json::Parse(Execute(empty, RequestFrom(
        R"({"operation":"list"})")));
    Check(listed["ok"].boolean() && listed["files"].size() == 0,
          "successful empty inventory is explicit");
    const auto cleared = Json::Parse(Execute(empty, RequestFrom(
        R"({"operation":"clear-all","account_id":123})")));
    Check(cleared["ok"].boolean() && cleared["accepted"].integer() == 0 &&
          cleared["failed"].integer() == 0 && empty.attempts.empty(),
          "empty clear is successful without a delete call");

    MockStorage unavailable;
    unavailable.files = MixedInventory();
    unavailable.listFails = true;
    const auto listing = Json::Parse(Execute(unavailable, RequestFrom(
        R"({"operation":"list"})")));
    Check(!listing["ok"].boolean() &&
          listing["error"].str() == "list_failed" && !listing.has("files"),
          "list failure cannot become an authoritative empty inventory");

    const auto clearing = Json::Parse(Execute(unavailable, RequestFrom(
        R"({"operation":"clear-all","account_id":123})")));
    Check(!clearing["ok"].boolean() && unavailable.attempts.empty(),
          "failed snapshot never starts deletion");

    unavailable.quotaFails = true;
    const auto quota = Json::Parse(Execute(unavailable, RequestFrom(
        R"({"operation":"quota"})")));
    Check(!quota["ok"].boolean() && quota["error"].str() == "quota_failed" &&
          !quota.has("quota"), "quota failure differs from zero capacity");
}

void ExactNumbersAndEscaping() {
    MockStorage storage;
    storage.quota = {std::numeric_limits<uint64_t>::max(), 9007199254740993ULL,
                     true, false};
    const auto text = Execute(storage, RequestFrom(R"({"operation":"quota"})"));
    Check(text.find("\"total_bytes\":18446744073709551615") != std::string::npos &&
          text.find("\"available_bytes\":9007199254740993") != std::string::npos,
          "uint64 quota retains precision during serialization");
    Check(text.find("\"account_enabled\":true") != std::string::npos &&
          text.find("\"app_enabled\":false") != std::string::npos &&
          storage.attempts.empty(), "quota preserves flags without deletions");

    const std::string special = "st/12/\b\f\n\r\t\\\".sav";
    storage.files = {{special, std::numeric_limits<uint64_t>::max(),
                      std::numeric_limits<int64_t>::min(), true}};
    const auto listing = Execute(storage, RequestFrom(R"({"operation":"list"})"));
    Check(listing.find("\"size\":18446744073709551615") != std::string::npos &&
          listing.find("\"timestamp\":-9223372036854775808") != std::string::npos,
          "file sizes and timestamps retain integer precision");
    Check(listing.find("\\u0008\\u000C\\n\\r\\t\\\\\\\"") != std::string::npos,
          "all filename control characters are escaped in result JSON");
    const auto parsed = Json::Parse(listing);
    Check(parsed["files"][size_t{0}]["name"].str() == special,
          "escaped filename result round-trips exactly");
}

void MetadataStorage() {
    namespace fs = std::filesystem;
    const auto directory = fs::temp_directory_path() /
        ("cloud760-storage-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
    fs::create_directory(directory);
    const auto input = directory / "input.bin", output = directory / "output.bin";
    auto call = [&](MockStorage& storage, const char* operation, const std::string& path,
                    const fs::path& file = {}) {
        auto request = Json::Object();
        request.objVal["operation"] = Json::String(operation);
        request.objVal["path"] = Json::String(path);
        if (!file.empty()) {
            const auto utf8 = file.u8string();
            request.objVal["local_file"] = Json::String(
                {reinterpret_cast<const char*>(utf8.data()), utf8.size()});
        }
        return Json::Parse(Execute(storage, RequestFrom(Json::Stringify(request))));
    };
    MockStorage storage;
    const std::vector<uint8_t> payload(5 * 1024 * 1024, 0x61);
    {
        std::ofstream data(input, std::ios::binary);
        data.write(reinterpret_cast<const char*>(payload.data()), payload.size());
    }
    const auto write = call(storage, "storage-write", "123/0/stats.json", input);
    Check(write["ok"].boolean() && storage.content["cr/123/0/stats.json"] == payload,
          "metadata payloads larger than JSON limit use verified binary transfers");
    Check(call(storage, "storage-read", "123/0/stats.json", output)["ok"].boolean(),
          "metadata can be pulled by a subsequent storage operation");
    std::ifstream restored(output, std::ios::binary);
    const std::vector<uint8_t> bytes(std::istreambuf_iterator<char>(restored), {});
    restored.close();
    Check(bytes == payload, "download preserves complete payload bytes");
    Check(call(storage, "storage-exists", "123/0/stats.json")["exists"].boolean() &&
          !call(storage, "storage-exists", "123/0/missing.json")["exists"].boolean(),
          "missing metadata is distinct from a transport failure");
    Check(call(storage, "storage-write", "124/0/stats.json", input)["error"].str() ==
          "steam_account_mismatch" && !storage.content.contains("cr/124/0/stats.json"),
          "metadata writes cannot cross the signed-in Steam account");
    storage.quota.appEnabled = false;
    Check(call(storage, "storage-write", "123/0/stats.json", input)["error"].str() == "cloud_disabled",
          "disabled Steam Cloud cannot be reported as synchronized");
    storage.quota.appEnabled = true;
    storage.writeFails = true;
    Check(!call(storage, "storage-write", "123/0/stats.json", input)["ok"].boolean(),
          "native write failure propagates");
    storage.writeFails = false;
    storage.corruptRead = true;
    Check(call(storage, "storage-write", "123/0/stats.json", input)["error"].str() ==
          "write_verification_failed", "a corrupt readback is not accepted as a successful upload");
    storage.corruptRead = false;
    storage.files = {{"cr/123/0/stats.json", payload.size(), 100, true},
                     {"cr/124/0/stats.json", 2, 100, true}, {"st/12/slot.sav", 3, 100, true}};
    const auto listed = call(storage, "storage-list", "");
    Check(listed["files"].size() == 1 && listed["files"][size_t{0}]["path"].str() == "123/0/stats.json",
          "provider inventory isolates its metadata from game saves and other accounts");
    fs::remove(input);
    fs::remove(output);
    fs::remove(directory);
}

void GenericFileStorage() {
    namespace fs = std::filesystem;
    const auto directory = fs::temp_directory_path() /
        ("cloud760-files-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count())) /
        fs::path(u8"二进制 空格");
    fs::create_directories(directory);
    const auto input = directory / "input.bin", output = directory / "output.bin";
    auto call = [&](MockStorage& storage, const char* operation, const std::string& name,
                    const fs::path& file = {}, uint32_t accountId = 123) {
        auto request = Json::Object();
        request.objVal["operation"] = Json::String(operation);
        request.objVal["account_id"] = Json::Number(accountId);
        request.objVal["name"] = Json::String(name);
        if (!file.empty()) {
            const auto utf8 = file.u8string();
            request.objVal["local_file"] = Json::String(
                {reinterpret_cast<const char*>(utf8.data()), utf8.size()});
        }
        return Json::Parse(Execute(storage, RequestFrom(Json::Stringify(request))));
    };
    const std::vector<uint8_t> payload{0, 1, 127, 128, 255, 0, 42};
    auto writePayload = [&](const std::vector<uint8_t>& bytes) {
        std::ofstream file(input, std::ios::binary | std::ios::trunc);
        if (!bytes.empty()) file.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
    };
    auto readPayload = [&] {
        std::ifstream file(output, std::ios::binary);
        return std::vector<uint8_t>(std::istreambuf_iterator<char>(file), {});
    };
    MockStorage storage;
    storage.content["cr/123/0/stats.json"] = {7};
    storage.content["screenshots/keep.jpg"] = {8};
    storage.content["st/123/slot.sav"] = {9};
    const std::string name = "st/12/存档 空格/slot.sav";
    writePayload(payload);
    const auto written = call(storage, "file-write", name, input);
    Check(written["ok"].boolean() && written["app_id"].integer() == 760 &&
          written["operation"].str() == "file-write" && written["account_id"].str() == "123" &&
          written["name"].str() == name && written["size"].integer() == payload.size(),
          "generic file writes return the bound identity and byte count");
    Check(storage.content[name] == payload && !storage.content.contains("cr/" + name),
          "generic files use the exact native st namespace without metadata wrapping");
    Check(call(storage, "file-read", name, output)["ok"].boolean() && readPayload() == payload,
          "generic reads retain binary content through Chinese and space payload paths");
    writePayload({});
    Check(call(storage, "file-write", "st/12/empty.sav", input)["size"].integer() == 0 &&
          storage.content.contains("st/12/empty.sav"), "empty files remain real uploaded files");
    Check(call(storage, "file-read", "st/12/empty.sav", output)["ok"].boolean() && readPayload().empty(),
          "reading an empty file truncates the local payload to zero bytes");
    Check(call(storage, "file-read", "st/12/missing.sav", output)["error"].str() == "file_not_found",
          "missing files are distinct from a successful empty-file read");
    storage.readFails = true;
    Check(call(storage, "file-read", name, output)["error"].str() == "read_failed",
          "native file read failures propagate");
    storage.readFails = false;
    writePayload(payload);
    storage.writeFails = true;
    Check(call(storage, "file-write", name, input)["error"].str() == "write_failed",
          "native file write rejection propagates");
    storage.writeFails = false;
    storage.corruptRead = true;
    Check(call(storage, "file-write", name, input)["error"].str() == "write_verification_failed",
          "generic uploads verify complete native readback before succeeding");
    storage.corruptRead = false;
    {
        std::ofstream sparse(input, std::ios::binary | std::ios::trunc);
    }
    fs::resize_file(input, MaxStorageBytes + 1);
    const auto writesBefore = storage.writes.size();
    Check(call(storage, "file-write", name, input)["error"].str() == "invalid_payload_file" &&
          storage.writes.size() == writesBefore, "oversized generic payloads never reach native write");
    storage.accountId = 124;
    for (const auto operation : {"file-read", "file-write", "file-delete"}) {
        const bool transfer = std::string_view(operation) != "file-delete";
        Check(call(storage, operation, name, transfer ? input : fs::path{})["error"].str() ==
              "account_mismatch", "Steam account switches reject all captured file operations");
    }
    Check(storage.writes.size() == writesBefore && storage.attempts.empty() &&
          storage.content[name] == payload, "account mismatch cannot mutate any remote file");
    storage.accountId = 123;
    for (const bool disableAccount : {true, false}) {
        storage.quota.accountEnabled = !disableAccount;
        storage.quota.appEnabled = disableAccount;
        Check(call(storage, "file-delete", name)["error"].str() == "cloud_disabled" &&
              storage.attempts.empty(), "both Cloud flags gate generic file deletion");
    }
    storage.quota.accountEnabled = storage.quota.appEnabled = true;
    storage.quotaFails = true;
    Check(call(storage, "file-delete", name)["error"].str() == "quota_failed" &&
          storage.attempts.empty(), "quota failure prevents file deletion");
    storage.quotaFails = false;
    storage.rejected.insert(name);
    Check(call(storage, "file-delete", name)["error"].str() == "delete_failed" &&
          storage.content.contains(name), "native file-delete rejection retains the file");
    storage.rejected.clear();
    const auto deleted = call(storage, "file-delete", name);
    Check(deleted["ok"].boolean() && deleted["accepted"].boolean() &&
          deleted["operation"].str() == "file-delete" && deleted["account_id"].str() == "123" &&
          !storage.content.contains(name), "generic file deletion reports native acceptance");
    const auto attemptsBefore = storage.attempts.size();
    Check(call(storage, "file-delete", name)["accepted"].boolean() &&
          storage.attempts.size() == attemptsBefore, "already absent files delete idempotently");
    Check(storage.content["st/123/slot.sav"] == std::vector<uint8_t>{9} &&
          storage.content["cr/123/0/stats.json"] == std::vector<uint8_t>{7} &&
          storage.content["screenshots/keep.jpg"] == std::vector<uint8_t>{8},
          "per-file operations isolate app 12, app 123, metadata and screenshots");
    fs::remove(input);
    fs::remove(output);
    fs::remove(directory);
    fs::remove(directory.parent_path());
}

} // namespace

int main() {
    ManagerAccountBinding();
    StrictRequests();
    ListingAndNamespaceIsolation();
    SnapshotAndPartialFailure();
    EmptyAndFailures();
    ExactNumbersAndEscaping();
    MetadataStorage();
    GenericFileStorage();
    std::printf("Steam760 cleanup tests passed (%d checks).\n", checks);
    return 0;
}
