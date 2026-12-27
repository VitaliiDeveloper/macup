extension StorageReport {
    func text(_ i18n: I18n) -> String {
        func sizes(_ logical: Int64, _ allocated: Int64) -> String {
            i18n.format("%s logical bytes, %s allocated bytes", logical, allocated)
        }
        var lines = [i18n.format("Storage in %s", JSON.quoted(scope))]
        if incomplete || groups.contains(where: \.incomplete) {
            lines.append(i18n.translate("Storage scan is incomplete. Some items could not be measured."))
        }
        if privateStateExcluded { lines.append(i18n.translate("Skipped the private macup state folder.")) }
        for reason in Skip.allCases where skipped.contains(reason) { lines.append(i18n.translate(reason.rawValue)) }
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
                let change = delta > 0 ? "+\(delta)" : String(delta)
                lines.append("  " + i18n.format("Change in allocated bytes: %s", change))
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
