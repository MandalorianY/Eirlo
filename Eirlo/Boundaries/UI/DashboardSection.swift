enum DashboardSection: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case curves = "Fan curves"
    case settings = "Settings"
    case about = "About"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2.fill"
        case .curves: "chart.xyaxis.line"
        case .settings: "gearshape.fill"
        case .about: "info.circle.fill"
        }
    }
}
