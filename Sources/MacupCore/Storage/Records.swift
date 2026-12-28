struct StorageItem {
    let path: String
    let logicalBytes: Int64
    let allocatedBytes: Int64
    let modified: Int64

    var json: String {
        "{\"path\":\"\(JSON.text(path))\",\"logical_bytes\":\(logicalBytes),\"allocated_bytes\":\(allocatedBytes),\"modified\":\(modified)}"
    }
}

struct StorageGroup {
    let group: String
    let scope: String
    var incomplete = false
    var truncated = false
    var logicalBytes: Int64 = 0
    var allocatedBytes: Int64 = 0
    var items: [StorageItem] = []
    var deltaBytes: Int64?
    var baselineMissing = false

    var json: String {
        var result = "{\"group\":\"\(JSON.text(group))\",\"scope\":\"\(JSON.text(scope))\",\"incomplete\":\(incomplete),\"truncated\":\(truncated),"
            + "\"logical_bytes\":\(logicalBytes),\"allocated_bytes\":\(allocatedBytes),\"items\":[\(items.map(\.json).joined(separator: ","))]"
        if baselineMissing { result += ",\"baseline_missing\":true" }
        else if let deltaBytes { result += ",\"delta_bytes\":\(deltaBytes)" }
        return result + "}"
    }
}

struct StorageReport {
    enum Skip: String, CaseIterable {
        case packages = "Skipped packages such as apps."
        case cloudItems = "Skipped cloud placeholders or items ending in .icloud."
        case symbolicLinks = "Skipped symbolic links."
        case foreignOwners = "Skipped items owned by another user."
        case otherVolumes = "Skipped other mounted volumes."
    }

    let scope: String
    var incomplete = false
    var groups: [StorageGroup] = []
    var matchedLogicalBytes: Int64?
    var matchedAllocatedBytes: Int64?
    var privateStateExcluded = false
    var skipped = Set<Skip>()
    var rootUnavailable = false

    var json: String {
        var result = "{\"scope\":\"\(JSON.text(scope))\",\"incomplete\":\(incomplete || groups.contains(where: \.incomplete)),"
            + "\"groups\":[\(groups.map(\.json).joined(separator: ","))]"
        if let matchedLogicalBytes { result += ",\"matched_logical_bytes\":\(matchedLogicalBytes)" }
        if let matchedAllocatedBytes { result += ",\"matched_allocated_bytes\":\(matchedAllocatedBytes)" }
        if privateStateExcluded { result += ",\"private_state_excluded\":true" }
        if skipped.contains(.packages) { result += ",\"skipped_packages\":true" }
        if skipped.contains(.cloudItems) { result += ",\"skipped_cloud_items\":true" }
        return result + "}"
    }
}
