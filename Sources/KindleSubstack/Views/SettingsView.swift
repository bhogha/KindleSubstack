import AppKit
import KindleSubstackCore
import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: AppViewModel
    @State private var showOAuthSetup = false

    private let weekdays: [(id: Int, name: String)] = [
        (1, "Sunday"),
        (2, "Monday"),
        (3, "Tuesday"),
        (4, "Wednesday"),
        (5, "Thursday"),
        (6, "Friday"),
        (7, "Saturday")
    ]

    var body: some View {
        Form {
            Section("Gmail OAuth 2.0") {
                HStack {
                    Text("Connection Status")
                    Spacer()
                    if viewModel.isGmailConnected {
                        Label(viewModel.connectedEmail ?? viewModel.settings.gmailAddress, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("Disconnected", systemImage: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }

                TextField("Gmail Address", text: $viewModel.settings.gmailAddress)
                TextField(
                    "Google OAuth Client ID",
                    text: $viewModel.settings.googleClientID,
                    prompt: Text("123456789-xxxx.apps.googleusercontent.com")
                )
                SecureField(
                    "Google OAuth Client Secret (Optional)",
                    text: $viewModel.googleClientSecret,
                    prompt: Text("GOCSPX-...")
                )

                HStack {
                    if viewModel.isGmailConnected {
                        Button("Reconnect Gmail") {
                            Task { await viewModel.connectGmail() }
                        }
                        Button("Disconnect", role: .destructive) {
                            Task { await viewModel.disconnectGmail() }
                        }
                    } else {
                        Button("Connect Gmail") {
                            if viewModel.settings.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                showOAuthSetup = true
                            } else {
                                Task { await viewModel.connectGmail() }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(viewModel.isBusy)

                        Button("Setup Guide…") {
                            showOAuthSetup = true
                        }
                    }
                }

                if let error = viewModel.errorBanner {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if let status = viewModel.statusBanner {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            Section("Kindle Delivery & Format") {
                TextField("Send-to-Kindle Email", text: $viewModel.settings.kindleEmail)
                Picker("Output Format", selection: $viewModel.settings.format) {
                    ForEach(DigestFormat.allCases, id: \.self) { format in
                        Text(format.rawValue).tag(format)
                    }
                }
                .pickerStyle(.segmented)

                Stepper("Lookback Window: \(viewModel.settings.lookbackDays) days", value: $viewModel.settings.lookbackDays, in: 1...30)
                Toggle("Filter Promotional & Discount Emails", isOn: $viewModel.settings.filterPromotionalEmails)
            }

            Section("Cover Images Folder") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        if viewModel.settings.coverFolderPath.isEmpty {
                            Text("No folder selected (uses generated e-ink cover)")
                                .foregroundStyle(.secondary)
                        } else {
                            Text(viewModel.settings.coverFolderPath)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("\(viewModel.folderImageCount) supported images found")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Choose Folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK, let url = panel.url {
                            viewModel.setCoverFolder(url: url)
                        }
                    }
                    if !viewModel.settings.coverFolderPath.isEmpty {
                        Button("Clear", role: .destructive) {
                            viewModel.clearCoverFolder()
                        }
                    }
                }

                Picker("Weekly Rotation", selection: $viewModel.settings.coverSelectionMode) {
                    ForEach(CoverSelectionMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Weekly Schedule (macOS launchd)") {
                Toggle("Enable Automatic Weekly Digest", isOn: $viewModel.settings.schedule.isEnabled)

                Picker("Day of Week", selection: $viewModel.settings.schedule.calendarWeekday) {
                    ForEach(weekdays, id: \.id) { day in
                        Text(day.name).tag(day.id)
                    }
                }

                HStack {
                    Text("Time (Local)")
                    Spacer()
                    Picker("Hour", selection: $viewModel.settings.schedule.hour) {
                        ForEach(0..<24, id: \.self) { h in
                            Text(String(format: "%02d", h)).tag(h)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 70)
                    Text(":")
                    Picker("Minute", selection: $viewModel.settings.schedule.minute) {
                        ForEach([0, 15, 30, 45], id: \.self) { m in
                            Text(String(format: "%02d", m)).tag(m)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 70)
                }

                HStack {
                    Label(
                        viewModel.isLaunchAgentInstalled ? "LaunchAgent Installed" : "LaunchAgent Not Installed",
                        systemImage: viewModel.isLaunchAgentInstalled ? "checkmark.shield.fill" : "shield"
                    )
                    .font(.caption)
                    .foregroundStyle(viewModel.isLaunchAgentInstalled ? .green : .secondary)

                    Spacer()

                    Button("Apply Schedule") {
                        viewModel.applySchedule()
                    }
                    .buttonStyle(.bordered)
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button("Save Settings") {
                        viewModel.saveSettings()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .sheet(isPresented: $showOAuthSetup) {
            GoogleOAuthSetupSheet(viewModel: viewModel)
        }
    }
}
