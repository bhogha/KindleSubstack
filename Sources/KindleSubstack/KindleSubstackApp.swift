import Foundation
import KindleSubstackCore
import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case history = "History"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .dashboard: return "newspaper"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
        }
    }
}

@main
struct KindleSubstackApp: App {
    @State private var viewModel = AppViewModel()
    @State private var selectedTab: MainTab = .dashboard

    init() {
        if CommandLine.arguments.contains("--run-scheduled") {
            Self.runHeadlessScheduledDigest()
        }
    }

    var body: some Scene {
        WindowGroup("Newsletters to Kindle", id: "main") {
            NavigationSplitView {
                List(MainTab.allCases, selection: $selectedTab) { tab in
                    Label(tab.rawValue, systemImage: tab.icon)
                        .tag(tab)
                }
                .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 200)
            } detail: {
                switch selectedTab {
                case .dashboard:
                    DashboardView(viewModel: viewModel)
                case .history:
                    HistoryView(viewModel: viewModel)
                case .settings:
                    SettingsView(viewModel: viewModel)
                }
            }
            .frame(minWidth: 820, idealWidth: 900, minHeight: 580)
        }

        MenuBarExtra("Newsletters to Kindle", systemImage: "books.vertical.fill") {
            MenuBarPopoverView(viewModel: viewModel)
        }
        .menuBarExtraStyle(.window)
    }

    private static func runHeadlessScheduledDigest() -> Never {
        Task.detached {
            let settings = SettingsStore().load()
            let pipeline = DigestPipeline()
            do {
                let entry = try await pipeline.run(
                    settings: settings,
                    sendToKindle: true,
                    allowDuplicateWeek: false
                )
                print("[Newsletters to Kindle] Scheduled digest sent: \(entry.digestTitle) (\(entry.articleCount) articles)")
                exit(0)
            } catch {
                fputs("[Newsletters to Kindle] Scheduled digest error: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }

        dispatchMain()
    }
}
