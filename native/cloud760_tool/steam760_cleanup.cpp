// SPDX-License-Identifier: MIT
// Adapted from CloudRedirect. See LICENSE and README.md in this directory.
#include "steam760_cleanup.h"

#include "json.h"
#include "steam760_storage.h"

#include <charconv>
#include <filesystem>
#include <limits>
#include <stdexcept>
#include <utility>

namespace Steam760Cleanup {
namespace {

bool ValidUtf8(std::string_view text) {
    size_t pos = 0;
    while (pos < text.size()) {
        const auto lead = static_cast<uint8_t>(text[pos++]);
        if (lead < 0x80) continue;

        uint32_t value = 0;
        uint32_t minimum = 0;
        unsigned remaining = 0;
        if (lead >= 0xc2 && lead <= 0xdf) {
            value = lead & 0x1f;
            minimum = 0x80;
            remaining = 1;
        } else if (lead >= 0xe0 && lead <= 0xef) {
            value = lead & 0x0f;
            minimum = 0x800;
            remaining = 2;
        } else if (lead >= 0xf0 && lead <= 0xf4) {
            value = lead & 7;
            minimum = 0x10000;
            remaining = 3;
        } else {
            return false;
        }

        if (remaining > text.size() - pos) return false;
        while (remaining--) {
            const auto byte = static_cast<uint8_t>(text[pos++]);
            if ((byte & 0xc0) != 0x80) return false;
            value = (value << 6) | (byte & 0x3f);
        }
        if (value < minimum || value > 0x10ffff ||
            (value >= 0xd800 && value <= 0xdfff))
            return false;
    }
    return true;
}

void AppendUtf8(std::string& out, uint32_t value) {
    if (value < 0x80) {
        out += static_cast<char>(value);
    } else if (value < 0x800) {
        out += static_cast<char>(0xc0 | (value >> 6));
        out += static_cast<char>(0x80 | (value & 0x3f));
    } else if (value < 0x10000) {
        out += static_cast<char>(0xe0 | (value >> 12));
        out += static_cast<char>(0x80 | ((value >> 6) & 0x3f));
        out += static_cast<char>(0x80 | (value & 0x3f));
    } else {
        out += static_cast<char>(0xf0 | (value >> 18));
        out += static_cast<char>(0x80 | ((value >> 12) & 0x3f));
        out += static_cast<char>(0x80 | ((value >> 6) & 0x3f));
        out += static_cast<char>(0x80 | (value & 0x3f));
    }
}

// This contract only contains strings, a string array and a uint32. Parse it
// directly instead of accepting the permissive legacy JSON parser's output.
class RequestParser {
public:
    explicit RequestParser(std::string_view input) : input_(input) {}

    bool Parse(Request& out, std::string& error) {
        error = "invalid_request";
        if (input_.size() > MaxRequestBytes ||
            !ValidUtf8(input_) || !Take('{')) return false;

        Request parsed;
        std::string operation;
        bool hasOperation = false;
        bool hasGame = false;
        bool hasFiles = false;
        bool hasPath = false;
        bool hasLocalFile = false;
        bool hasAccount = false;
        bool hasName = false;

        if (!Take('}')) {
            for (;;) {
                std::string key;
                if (!ReadString(key) || !Take(':')) return false;

                if (key == "operation") {
                    if (hasOperation || !ReadString(operation)) return false;
                    hasOperation = true;
                } else if (key == "game_app_id") {
                    if (hasGame) return false;
                    hasGame = true;
                    if (!ReadUint32(parsed.gameAppId) ||
                        parsed.gameAppId == 0 || parsed.gameAppId == 760) {
                        error = "invalid_game_app_id";
                        return false;
                    }
                } else if (key == "files") {
                    if (hasFiles) return false;
                    hasFiles = true;
                    if (!ReadFiles(parsed.files)) {
                        error = "invalid_files";
                        return false;
                    }
                } else if (key == "path") {
                    if (hasPath || !ReadString(parsed.path)) return false;
                    hasPath = true;
                } else if (key == "local_file") {
                    if (hasLocalFile || !ReadString(parsed.localFile)) return false;
                    hasLocalFile = true;
                } else if (key == "account_id") {
                    if (hasAccount) return false;
                    hasAccount = true;
                    if (!ReadUint32(parsed.accountId) || !parsed.accountId) {
                        error = "invalid_account_id";
                        return false;
                    }
                } else if (key == "name") {
                    if (hasName || !ReadString(parsed.name)) return false;
                    hasName = true;
                } else {
                    return false;
                }

                if (Take('}')) break;
                if (!Take(',')) return false;
            }
        }

        SkipWhitespace();
        if (pos_ != input_.size()) return false;
        if (!hasOperation) {
            error = "invalid_operation";
            return false;
        }

        if (operation.starts_with("storage-")) {
            if (hasFiles || hasGame || hasAccount || hasName || !hasPath) return false;
            if (operation == "storage-list") parsed.operation = Operation::StorageList;
            else if (operation == "storage-read") parsed.operation = Operation::StorageRead;
            else if (operation == "storage-write") parsed.operation = Operation::StorageWrite;
            else if (operation == "storage-exists") parsed.operation = Operation::StorageExists;
            else if (operation == "storage-delete") parsed.operation = Operation::StorageDelete;
            else { error = "invalid_operation"; return false; }
            const bool transfer = parsed.operation == Operation::StorageRead ||
                                  parsed.operation == Operation::StorageWrite;
            if (transfer != hasLocalFile ||
                !ValidStoragePath(parsed.path, parsed.operation == Operation::StorageList))
                return false;
            if (transfer && !ValidPayloadPath(parsed.localFile)) return false;
        } else if (operation.starts_with("file-")) {
            if (hasFiles || hasGame || hasPath || !hasAccount || !hasName ||
                !ValidGameFileName(parsed.name)) return false;
            if (operation == "file-read") parsed.operation = Operation::FileRead;
            else if (operation == "file-write") parsed.operation = Operation::FileWrite;
            else if (operation == "file-delete") parsed.operation = Operation::FileDelete;
            else { error = "invalid_operation"; return false; }
            const bool transfer = parsed.operation != Operation::FileDelete;
            if (transfer != hasLocalFile ||
                (transfer && !ValidPayloadPath(parsed.localFile))) return false;
        } else if (hasPath || hasLocalFile || hasName) {
            return false;
        } else if (operation == "list") {
            parsed.operation = Operation::List;
            if (hasFiles || hasAccount) return false;
        } else if (operation == "quota") {
            parsed.operation = Operation::Quota;
            if (hasFiles || hasGame || hasAccount) return false;
        } else if (operation == "delete") {
            parsed.operation = Operation::DeleteFiles;
            if (hasGame || !hasFiles || parsed.files.empty()) {
                error = "invalid_files";
                return false;
            }
        } else if (operation == "clear-game") {
            parsed.operation = Operation::ClearGame;
            if (!hasGame || hasFiles) {
                error = "invalid_game_app_id";
                return false;
            }
        } else if (operation == "clear-all") {
            parsed.operation = Operation::ClearAll;
            if (hasGame || hasFiles) return false;
        } else {
            error = "invalid_operation";
            return false;
        }

        if (parsed.operation >= Operation::DeleteFiles &&
            parsed.operation <= Operation::ClearAll && !hasAccount) {
            error = "invalid_account_id";
            return false;
        }

        out = std::move(parsed);
        error.clear();
        return true;
    }

private:
    static bool ValidPayloadPath(const std::string& value) {
        try {
            return value.find('\0') == std::string::npos &&
                std::filesystem::path(std::u8string(value.begin(), value.end())).is_absolute();
        } catch (const std::exception&) {
            return false;
        }
    }

    void SkipWhitespace() {
        while (pos_ < input_.size()) {
            const char c = input_[pos_];
            if (c != ' ' && c != '\t' && c != '\r' && c != '\n') break;
            ++pos_;
        }
    }

    bool Take(char expected) {
        SkipWhitespace();
        if (pos_ == input_.size() || input_[pos_] != expected) return false;
        ++pos_;
        return true;
    }

    bool ReadHex4(uint32_t& value) {
        if (input_.size() - pos_ < 4) return false;
        value = 0;
        for (unsigned i = 0; i < 4; ++i) {
            const char c = input_[pos_++];
            unsigned digit;
            if (c >= '0' && c <= '9') digit = c - '0';
            else if (c >= 'a' && c <= 'f') digit = c - 'a' + 10;
            else if (c >= 'A' && c <= 'F') digit = c - 'A' + 10;
            else return false;
            value = (value << 4) | digit;
        }
        return true;
    }

    bool ReadString(std::string& out) {
        if (!Take('"')) return false;
        out.clear();
        while (pos_ < input_.size()) {
            const auto c = static_cast<uint8_t>(input_[pos_++]);
            if (c == '"') return true;
            if (c < 0x20) return false;
            if (c != '\\') {
                out += static_cast<char>(c);
                continue;
            }
            if (pos_ == input_.size()) return false;
            switch (input_[pos_++]) {
            case '"': out += '"'; break;
            case '\\': out += '\\'; break;
            case '/': out += '/'; break;
            case 'b': out += '\b'; break;
            case 'f': out += '\f'; break;
            case 'n': out += '\n'; break;
            case 'r': out += '\r'; break;
            case 't': out += '\t'; break;
            case 'u': {
                uint32_t value;
                if (!ReadHex4(value)) return false;
                if (value >= 0xd800 && value <= 0xdbff) {
                    if (input_.size() - pos_ < 2 ||
                        input_[pos_] != '\\' || input_[pos_ + 1] != 'u')
                        return false;
                    pos_ += 2;
                    uint32_t low;
                    if (!ReadHex4(low) || low < 0xdc00 || low > 0xdfff)
                        return false;
                    value = 0x10000 + ((value - 0xd800) << 10) + low - 0xdc00;
                } else if (value >= 0xdc00 && value <= 0xdfff) {
                    return false;
                }
                AppendUtf8(out, value);
                break;
            }
            default:
                return false;
            }
        }
        return false;
    }

    bool ReadUint32(uint32_t& out) {
        SkipWhitespace();
        if (pos_ == input_.size() ||
            input_[pos_] < '0' || input_[pos_] > '9')
            return false;
        const bool leadingZero = input_[pos_] == '0';
        uint32_t value = 0;
        size_t digits = 0;
        while (pos_ < input_.size() &&
               input_[pos_] >= '0' && input_[pos_] <= '9') {
            const uint32_t digit = input_[pos_++] - '0';
            if (value > (std::numeric_limits<uint32_t>::max() - digit) / 10)
                return false;
            value = value * 10 + digit;
            ++digits;
        }
        if (leadingZero && digits > 1) return false;
        out = value;
        return true;
    }

    bool ReadFiles(std::vector<std::string>& out) {
        if (!Take('[')) return false;
        if (Take(']')) return true;
        for (;;) {
            std::string name;
            if (!ReadString(name) || name.empty() ||
                name.find('\0') != std::string::npos)
                return false;
            out.push_back(std::move(name));
            if (Take(']')) return true;
            if (!Take(',')) return false;
        }
    }

    std::string_view input_;
    size_t pos_ = 0;
};

const char* OperationName(Operation operation) {
    switch (operation) {
    case Operation::List: return "list";
    case Operation::Quota: return "quota";
    case Operation::DeleteFiles: return "delete";
    case Operation::ClearGame: return "clear-game";
    case Operation::ClearAll: return "clear-all";
    case Operation::StorageList: return "storage-list";
    case Operation::StorageRead: return "storage-read";
    case Operation::StorageWrite: return "storage-write";
    case Operation::StorageExists: return "storage-exists";
    case Operation::StorageDelete: return "storage-delete";
    case Operation::FileRead: return "file-read";
    case Operation::FileWrite: return "file-write";
    case Operation::FileDelete: return "file-delete";
    }
    return "";
}

std::string Quote(std::string_view value) {
    // Stringify escapes every ASCII control byte, including backspace/formfeed.
    return Json::Stringify(Json::String(std::string(value)));
}

const char* Bool(bool value) {
    return value ? "true" : "false";
}

std::string BeginResult(Operation operation, bool ok) {
    return std::string("{\"ok\":") + Bool(ok) +
        ",\"app_id\":760,\"operation\":" + Quote(OperationName(operation));
}

std::string ErrorResult(Operation operation, const char* error) {
    return BeginResult(operation, false) + ",\"error\":" + Quote(error) + "}";
}

std::string Prefix(uint32_t appId) {
    return "st/" + std::to_string(appId) + "/";
}

} // namespace

bool ParseRequest(std::string_view json, Request& out, std::string& error) {
    return RequestParser(json).Parse(out, error);
}

std::string Execute(Storage& storage, const Request& request) {
    if (IsStorageOperation(request.operation)) return ExecuteStorage(storage, request);
    if (IsFileOperation(request.operation)) return ExecuteFile(storage, request);
    if (request.operation == Operation::Quota) {
        Quota quota;
        if (!storage.GetQuota(quota))
            return ErrorResult(request.operation, "quota_failed");

        return BeginResult(request.operation, true) +
            ",\"quota\":{\"total_bytes\":" + std::to_string(quota.total) +
            ",\"available_bytes\":" + std::to_string(quota.available) +
            ",\"account_enabled\":" + Bool(quota.accountEnabled) +
            ",\"app_enabled\":" + Bool(quota.appEnabled) + "}}";
    }

    if (request.operation != Operation::List && storage.AccountId() != request.accountId)
        return ErrorResult(request.operation, "account_mismatch");

    std::vector<std::string> names;
    if (request.operation == Operation::DeleteFiles) {
        names = request.files;
    } else {
        std::vector<File> files;
        if (!storage.List(files))
            return ErrorResult(request.operation, "list_failed");

        const std::string prefix = request.gameAppId
            ? Prefix(request.gameAppId) : std::string();

        if (request.operation == Operation::List) {
            std::string out = BeginResult(request.operation, true) +
                ",\"inventory\":\"steam_known_files\",\"account_id\":" +
                Quote(std::to_string(storage.AccountId())) + ",\"files\":[";
            bool first = true;
            for (const auto& file : files) {
                if (!prefix.empty() && !file.name.starts_with(prefix)) continue;
                if (!first) out += ',';
                first = false;
                out += "{\"name\":" + Quote(file.name) +
                    ",\"size\":" + std::to_string(file.size) +
                    ",\"timestamp\":" + std::to_string(file.timestamp) +
                    ",\"persisted\":" + Bool(file.persisted) + "}";
            }
            return out + "]}";
        }

        // Complete the snapshot before a deletion changes native indices.
        for (const auto& file : files) {
            if (request.operation == Operation::ClearAll ||
                file.name.starts_with(prefix))
                names.push_back(file.name);
        }
    }

    uint64_t accepted = 0;
    uint64_t failed = 0;
    std::string results = "[";
    bool first = true;
    for (const auto& name : names) {
        bool ok;
        try {
            ok = storage.DeleteFile(name);
        } catch (const std::runtime_error&) {
            // Preserve completed results when one remote deletion fails.
            ok = false;
        }
        if (ok) ++accepted;
        else ++failed;
        if (!first) results += ',';
        first = false;
        results += "{\"name\":" + Quote(name) +
            ",\"accepted\":" + Bool(ok) + "}";
    }
    results += ']';

    std::string out = BeginResult(request.operation, failed == 0) +
        ",\"accepted\":" + std::to_string(accepted) +
        ",\"failed\":" + std::to_string(failed) +
        ",\"results\":" + results;
    if (failed) out += ",\"error\":\"delete_failed\"";
    return out + "}";
}

} // namespace Steam760Cleanup
