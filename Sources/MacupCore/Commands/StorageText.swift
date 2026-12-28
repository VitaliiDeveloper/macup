enum StorageText {
    static func size(_ bytes: Int64) -> String {
        let units = ["B", "KiB", "MiB", "GiB", "TiB", "PiB", "EiB"]
        var value = Double(bytes)
        var unit = 0
        while abs(value) >= 1024 {
            value /= 1024
            unit += 1
        }
        return Awk.format(unit == 0 ? "%.0f" : "%.1f", value) + " " + units[unit]
    }

    static func sizes(_ i18n: I18n, _ logical: Int64, _ allocated: Int64) -> String {
        i18n.format("%s logical, %s allocated", size(logical), size(allocated))
    }
}

extension StorageReport {
    func text(_ i18n: I18n) -> String {
        func sizes(_ logical: Int64, _ allocated: Int64) -> String {
            StorageText.sizes(i18n, logical, allocated)
        }
        var lines = [i18n.format("Storage in %s", JSON.quoted(scope))]
        if rootUnavailable && skipped.isEmpty {
            lines.append(i18n.translate("Folder not found or not accessible. Check the exact name and use a local folder without symbolic links."))
        } else if incomplete || groups.contains(where: \.incomplete) {
            lines.append(i18n.translate("Storage scan is incomplete. Some items could not be measured."))
        }
        if privateStateExcluded { lines.append(i18n.translate("Skipped the private macup state folder.")) }
        for reason in Skip.allCases where skipped.contains(reason) { lines.append(i18n.translate(reason.rawValue)) }
        if rootUnavailable { return lines.joined(separator: "\n") }
        if groups.isEmpty && !incomplete { lines.append(i18n.translate("No duplicate groups found.")) }
        for group in groups {
            let label: String
            switch group.group {
            case "children": label = "Immediate contents"
            case "large_files": label = "Files over 1 GiB"
            case "old_downloads": label = "Downloads at least 91 days old"
            case "installers": label = "Installers"
            case "archives": label = "Archives"
            case "duplicates": label = "Exact duplicates"
            default: label = group.group
            }
            lines.append("\n\(i18n.translate(label))  \(sizes(group.logicalBytes, group.allocatedBytes))")
            if group.scope != scope { lines.append("  \(JSON.quoted(group.scope))") }
            if group.baselineMissing { lines.append("  " + i18n.translate("No previous measurement.")) }
            if let delta = group.deltaBytes {
                let change = (delta > 0 ? "+" : "") + StorageText.size(delta)
                lines.append("  " + i18n.format("Change in allocated space: %s", change))
            }
            if group.truncated { lines.append("  " + i18n.format("Showing the first %s items. Totals include all matches.", group.items.count)) }
            for item in group.items {
                let modified = Run.date("%Y-%m-%d %H:%M:%S %z", Int(item.modified))
                lines.append("  \(JSON.quoted(item.path))  \(sizes(item.logicalBytes, item.allocatedBytes))  \(i18n.format("modified %s", modified))")
            }
        }
        if let matchedLogicalBytes, let matchedAllocatedBytes {
            lines.append("\n" + i18n.format("Unique filter matches: %s", sizes(matchedLogicalBytes, matchedAllocatedBytes)))
        }
        return lines.joined(separator: "\n")
    }
}

extension ReviewedTrash.Outcome {
    func text(_ i18n: I18n) -> String {
        let label: String
        switch result {
        case "trashed": label = "Moved to Trash"
        case "refused": label = "Refused"
        default: label = "Failed"
        }
        var line = i18n.translate(label)
        if !path.isEmpty { line += "  \(JSON.quoted(path))" }
        if let destination { line += " → \(JSON.quoted(destination))" }
        if let reason { line += " (\(reason))" }
        if reason == ReviewedTrash.Failure.recoveryRequired.rawValue {
            line += "\n" + i18n.translate("Check Trash and the macup-recovery folder beside the original. Restore only to a vacant path.")
        }
        return line
    }
}
