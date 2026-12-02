// SPDX-License-Identifier: MIT
#include "steam760_storage.h"
#include "json.h"

#include <charconv>
#include <filesystem>
#include <fstream>

namespace Steam760Cleanup {

bool ValidStoragePath(std::string_view path, bool prefix) {
    if (prefix && path.empty()) return true;
    if (path.empty() || path.front() == '/' || path.find_first_of("\\:") != path.npos)
        return false;
    for (const unsigned char c : path) if (c < 0x20 || c == 0x7f) return false;
    size_t start = 0, segment = 0;
    while (start < path.size()) {
        const auto end = path.find('/', start);
        const auto part = path.substr(start, end == path.npos ? path.size() - start : end - start);
        if (part.empty() || part == "." || part == "..") return false;
        if (segment == 0) {
            uint32_t account = 0;
            const auto parsed = std::from_chars(part.data(), part.data() + part.size(), account);
            if (!account || part.front() == '0' || parsed.ec != std::errc{} ||
                parsed.ptr != part.data() + part.size()) return false;
        } else if (segment == 1) {
            uint32_t appId = 0;
            const auto parsed = std::from_chars(part.data(), part.data() + part.size(), appId);
            if ((part.size() > 1 && part.front() == '0') || parsed.ec != std::errc{} ||
                parsed.ptr != part.data() + part.size()) return false;
        }
        ++segment;
        if (end == path.npos) break;
        start = end + 1;
    }
    return prefix || (segment >= 3 && path.back() != '/');
}

bool ValidGameFileName(std::string_view name) {
    if (!name.starts_with("st/") || name.back() == '/' ||
        name.find_first_of("\\:") != name.npos) return false;
    for (const unsigned char c : name) if (c < 0x20 || c == 0x7f) return false;
    const auto gameEnd = name.find('/', 3);
    if (gameEnd == name.npos) return false;
    const auto game = name.substr(3, gameEnd - 3);
    uint32_t appId = 0;
    const auto parsed = std::from_chars(game.data(), game.data() + game.size(), appId);
    if (game.empty() || game.front() == '0' || !appId || appId == 760 ||
        parsed.ec != std::errc{} || parsed.ptr != game.data() + game.size()) return false;
    size_t start = gameEnd + 1;
    while (start < name.size()) {
        const auto end = name.find('/', start);
        const auto part = name.substr(start, end == name.npos ? name.size() - start : end - start);
        if (part.empty() || part == "." || part == "..") return false;
        if (end == name.npos) return true;
        start = end + 1;
    }
    return false;
}

std::string ExecuteFile(Storage& storage, const Request& request) {
    auto result = Json::Object();
    const char* operation = request.operation == Operation::FileRead ? "file-read" :
        request.operation == Operation::FileWrite ? "file-write" : "file-delete";
    result.objVal["app_id"] = Json::Number(760);
    result.objVal["operation"] = Json::String(operation);
    result.objVal["account_id"] = Json::String(std::to_string(request.accountId));
    result.objVal["name"] = Json::String(request.name);
    auto finish = [&](const char* error = nullptr) {
        Json::Value success;
        success.type = Json::Type::Bool;
        success.boolVal = error == nullptr;
        result.objVal["ok"] = success;
        if (error) result.objVal["error"] = Json::String(error);
        return Json::Stringify(result);
    };
    if (storage.AccountId() != request.accountId) return finish("account_mismatch");
    Quota quota;
    if (!storage.GetQuota(quota)) return finish("quota_failed");
    if (!quota.accountEnabled || !quota.appEnabled) return finish("cloud_disabled");
    if (request.operation == Operation::FileDelete) {
        if (storage.FileExists(request.name) && !storage.DeleteFile(request.name))
            return finish("delete_failed");
        Json::Value accepted;
        accepted.type = Json::Type::Bool;
        accepted.boolVal = true;
        result.objVal["accepted"] = accepted;
        return finish();
    }
    try {
        const auto local = std::filesystem::path(
            std::u8string(request.localFile.begin(), request.localFile.end()));
        std::vector<uint8_t> bytes;
        if (request.operation == Operation::FileRead) {
            if (!storage.FileExists(request.name)) return finish("file_not_found");
            if (!storage.ReadFile(request.name, bytes) || bytes.size() > MaxStorageBytes)
                return finish("read_failed");
            std::ofstream output(local, std::ios::binary | std::ios::trunc);
            if (!bytes.empty()) output.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
            output.close();
            if (!output) return finish("payload_write_failed");
        } else {
            std::ifstream input(local, std::ios::binary | std::ios::ate);
            if (!input || input.tellg() < 0 || static_cast<uint64_t>(input.tellg()) > MaxStorageBytes)
                return finish("invalid_payload_file");
            bytes.resize(static_cast<size_t>(input.tellg()));
            input.seekg(0);
            if (!bytes.empty()) input.read(reinterpret_cast<char*>(bytes.data()), bytes.size());
            if (!input) return finish("payload_read_failed");
            if (!storage.WriteFile(request.name, bytes)) return finish("write_failed");
            std::vector<uint8_t> verify;
            if (!storage.ReadFile(request.name, verify) || verify != bytes)
                return finish("write_verification_failed");
        }
        result.objVal["size"] = Json::Number(static_cast<double>(bytes.size()));
        return finish();
    } catch (const std::filesystem::filesystem_error&) {
        return finish("payload_io_failed");
    }
}

std::string ExecuteStorage(Storage& storage, const Request& request) {
    auto result = Json::Object();
    result.objVal["app_id"] = Json::Number(760);
    auto finish = [&](const char* error = nullptr) {
        Json::Value success;
        success.type = Json::Type::Bool;
        success.boolVal = error == nullptr;
        result.objVal["ok"] = success;
        if (error) result.objVal["error"] = Json::String(error);
        return Json::Stringify(result);
    };
    const uint32_t accountId = storage.AccountId();
    if (!accountId) return finish("steam_user_not_logged_in");
    const auto account = std::to_string(accountId) + "/";
    if (!request.path.empty() && !request.path.starts_with(account))
        return finish("steam_account_mismatch");
    Quota quota;
    if (!storage.GetQuota(quota)) return finish("quota_failed");
    if (!quota.accountEnabled || !quota.appEnabled) return finish("cloud_disabled");

    // Keep plugin metadata separate from st/<game>/, screenshots and other
    // users' paths. The signed-in user is checked before every transfer.
    const auto name = "cr/" + request.path;
    if (request.operation == Operation::StorageList) {
        std::vector<File> files;
        if (!storage.List(files)) return finish("list_failed");
        auto values = Json::Array();
        const auto prefix = "cr/" + (request.path.empty() ? account : request.path);
        for (const auto& file : files) {
            if (!file.name.starts_with(prefix)) continue;
            const auto logical = file.name.substr(3);
            if (!ValidStoragePath(logical, false)) return finish("invalid_storage_inventory");
            auto value = Json::Object();
            value.objVal["path"] = Json::String(logical);
            value.objVal["size"] = Json::Number(static_cast<double>(file.size));
            value.objVal["timestamp"] = Json::Number(static_cast<double>(file.timestamp));
            values.arrVal.push_back(std::move(value));
        }
        result.objVal["files"] = std::move(values);
        return finish();
    }
    if (request.operation == Operation::StorageExists) {
        Json::Value exists;
        exists.type = Json::Type::Bool;
        exists.boolVal = storage.FileExists(name);
        result.objVal["exists"] = exists;
        return finish();
    }
    if (request.operation == Operation::StorageDelete) {
        return finish(!storage.FileExists(name) || storage.DeleteFile(name)
                      ? nullptr : "delete_failed");
    }
    try {
        const auto local = std::filesystem::path(std::u8string(request.localFile.begin(), request.localFile.end()));
        std::vector<uint8_t> bytes;
        if (request.operation == Operation::StorageRead) {
            if (!storage.FileExists(name)) return finish("file_not_found");
            if (!storage.ReadFile(name, bytes)) return finish("read_failed");
            std::ofstream output(local, std::ios::binary | std::ios::trunc);
            if (!bytes.empty()) output.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
            output.close();
            if (!output) return finish("payload_write_failed");
        } else {
            std::ifstream input(local, std::ios::binary | std::ios::ate);
            if (!input || input.tellg() < 0 || static_cast<uint64_t>(input.tellg()) > MaxStorageBytes)
                return finish("invalid_payload_file");
            bytes.resize(static_cast<size_t>(input.tellg()));
            input.seekg(0);
            if (!bytes.empty()) input.read(reinterpret_cast<char*>(bytes.data()), bytes.size());
            if (!input) return finish("payload_read_failed");
            if (!storage.WriteFile(name, bytes)) return finish("write_failed");
            std::vector<uint8_t> verify;
            if (!storage.ReadFile(name, verify) || verify != bytes) return finish("write_verification_failed");
        }
        result.objVal["size"] = Json::Number(static_cast<double>(bytes.size()));
        return finish();
    } catch (const std::filesystem::filesystem_error&) {
        return finish("payload_io_failed");
    }
}

} // namespace Steam760Cleanup
