extension AIStorageInventory.Report {
    func text(_ i18n: I18n) -> String {
        var lines = [tool.title, "  " + i18n.translate("Activity unknown. Inventory only.")]
        if incomplete { lines.append("  " + i18n.translate("Storage scan is incomplete. Some items could not be measured.")) }
        for root in roots {
            let host = root.knownHost.map { "  " + i18n.format("Known host %s", $0) } ?? ""
            lines.append("  \(JSON.quoted(root.path))  \(i18n.translate(root.status.title))\(host)")
        }
        for reason in StorageReport.Skip.allCases where skipped.contains(reason) {
            lines.append("  " + i18n.translate(reason.rawValue))
        }
        for category in tool.categories {
            let group = totals[category]
            let sizes = StorageText.sizes(i18n, group?.logicalBytes ?? 0, group?.allocatedBytes ?? 0)
            lines.append("  \(i18n.translate(category.title))  \(sizes)")
            lines.append("    " + i18n.translate(category.review.title))
        }
        for ranking in AIStorageInventory.Ranking.allCases {
            guard let group = rankings[ranking] else { continue }
            lines.append("  " + i18n.translate(ranking.title))
            if group.truncated { lines.append("    " + i18n.translate("Showing the 10 largest measured entries.")) }
            for item in group.items {
                let size = StorageText.sizes(i18n, item.logicalBytes, item.allocatedBytes)
                lines.append("    \(JSON.quoted(item.path))  \(size)")
            }
        }
        return lines.joined(separator: "\n")
    }

    var json: String {
        let sources = roots.map { root in
            let host = root.knownHost.map { ",\"known_host\":\(JSON.quoted($0))" } ?? ""
            return "{\"path\":\(JSON.quoted(root.path)),\"status\":\"\(root.status.rawValue)\"\(host)}"
        }
        let skips = StorageReport.Skip.allCases.filter { skipped.contains($0) }.map { JSON.quoted($0.code) }
        let categories = tool.categories.map { category in
            let total = totals[category]
            return "{\"category\":\"\(category.rawValue)\",\"logical_bytes\":\(total?.logicalBytes ?? 0),"
                + "\"allocated_bytes\":\(total?.allocatedBytes ?? 0),\"review_reason\":\"\(category.review.rawValue)\"}"
        }
        let lists = AIStorageInventory.Ranking.allCases.compactMap { ranking -> String? in
            guard let group = rankings[ranking] else { return nil }
            let items = group.items.map { item in
                if ranking == .visualizationIDs {
                    return String(item.json.dropLast()) + ",\"id\":\(JSON.quoted(SafePaths.lastName(item.path)))}"
                }
                return item.json
            }
            return "{\"kind\":\"\(ranking.rawValue)\",\"truncated\":\(group.truncated),\"items\":[\(items.joined(separator: ","))]}"
        }
        return "{\"tool\":\"\(tool.rawValue)\",\"activity\":\"unknown\",\"incomplete\":\(incomplete),"
            + "\"roots\":[\(sources.joined(separator: ","))],\"skipped\":[\(skips.joined(separator: ","))],"
            + "\"categories\":[\(categories.joined(separator: ","))],\"rankings\":[\(lists.joined(separator: ","))]}"
    }
}

private extension StorageWalker.Status {
    var title: String {
        switch self {
        case .complete: return "Measured"
        case .missing: return "Folder absent"
        case .excluded: return "Excluded"
        case .incomplete: return "Partially measured"
        case .unavailable: return "Folder unavailable"
        }
    }
}

private extension StorageReport.Skip {
    var code: String {
        switch self {
        case .packages: return "packages"
        case .cloudItems: return "cloud_items"
        case .symbolicLinks: return "symbolic_links"
        case .foreignOwners: return "foreign_owners"
        case .otherVolumes: return "other_volumes"
        }
    }
}
