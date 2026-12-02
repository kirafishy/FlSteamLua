// SPDX-License-Identifier: MIT
#pragma once

#include "steam760_cleanup.h"

namespace Steam760Cleanup {

// Uses the signed-in Steam client's UnifiedMessages connection. File contents
// and inventory come from Cloud servers, independently of userdata/760 caches.
class RemoteFiles final {
public:
    explicit RemoteFiles(void* messages) : messages_(messages) {}

    bool GetQuota(Quota& quota);
    bool List(std::vector<File>& files);
    bool Exists(const std::string& name);
    bool Read(const std::string& name, std::vector<uint8_t>& bytes);
    bool Write(const std::string& name, const std::vector<uint8_t>& bytes);
    bool Delete(const std::string& name);

private:
    std::vector<uint8_t> Call(const char* method, const std::vector<uint8_t>& request);
    void* messages_;
};

} // namespace Steam760Cleanup
