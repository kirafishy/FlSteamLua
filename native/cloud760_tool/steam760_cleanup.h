// SPDX-License-Identifier: MIT
// Adapted from CloudRedirect. See LICENSE and README.md in this directory.
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace Steam760Cleanup {

inline constexpr std::size_t MaxRequestBytes = 4 * 1024 * 1024;
inline constexpr std::size_t MaxStorageBytes = 64 * 1024 * 1024;

struct File {
    std::string name;
    uint64_t size = 0;
    int64_t timestamp = 0;
    bool persisted = false;
};

struct Quota {
    uint64_t total = 0;
    uint64_t available = 0;
    bool accountEnabled = false;
    bool appEnabled = false;
};

class Storage {
public:
    virtual ~Storage() = default;
    virtual bool GetQuota(Quota& out) = 0;
    virtual bool List(std::vector<File>& out) = 0;
    virtual bool DeleteFile(const std::string& name) = 0;
    virtual uint32_t AccountId() const = 0;
    virtual bool FileExists(const std::string& name) = 0;
    virtual bool ReadFile(const std::string& name, std::vector<uint8_t>& out) = 0;
    virtual bool WriteFile(const std::string& name, const std::vector<uint8_t>& data) = 0;
};

enum class Operation {
    List, Quota, DeleteFiles, ClearGame, ClearAll,
    StorageList, StorageRead, StorageWrite, StorageExists, StorageDelete,
    FileRead, FileWrite, FileDelete,
};

struct Request {
    Operation operation = Operation::List;
    std::vector<std::string> files;
    uint32_t gameAppId = 0;
    std::string path;
    std::string localFile;
    // Expected account for file operations and manager deletion requests.
    uint32_t accountId = 0;
    std::string name;
};

inline bool IsStorageOperation(Operation operation) {
    return operation >= Operation::StorageList && operation <= Operation::StorageDelete;
}

inline bool IsFileOperation(Operation operation) {
    return operation >= Operation::FileRead && operation <= Operation::FileDelete;
}

// Strict public request boundary. Failed parsing leaves out unchanged.
bool ParseRequest(std::string_view json, Request& out, std::string& error);

// Storage is bound to AppID 760 and uses its server inventory. A successful
// deletion is confirmed against that inventory. Clear operations snapshot names
// before beginning deletion and retain per-file outcomes on partial failure.
// Manager deletions check the expected account before listing or deleting files.
std::string Execute(Storage& storage, const Request& request);

} // namespace Steam760Cleanup
