import SwiftUI

extension Severity {
    var color: Color {
        switch self {
        case .info: return .blue
        case .minor: return .yellow
        case .moderate: return .orange
        case .severe: return .red
        }
    }

    var icon: String {
        switch self {
        case .info: return "info.circle.fill"
        case .minor: return "exclamationmark.circle.fill"
        case .moderate: return "exclamationmark.triangle.fill"
        case .severe: return "xmark.octagon.fill"
        }
    }
}

struct SeverityBadge: View {
    let severity: Severity

    var body: some View {
        Text(severity.label.uppercased())
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(severity.color.opacity(0.2), in: Capsule())
            .foregroundStyle(severity.color)
    }
}

/// Shown on tabs that need an adapter connection.
struct NotConnectedView: View {
    var body: some View {
        ContentUnavailableView("Not connected",
                               systemImage: "bolt.slash",
                               description: Text("Open the Connect tab, plug in your adapter and pick it from the list - or try the demo truck."))
    }
}
