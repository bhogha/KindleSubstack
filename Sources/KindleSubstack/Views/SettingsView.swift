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
            Section("Email Account") {
                Picker("Provider", selection: $viewModel.settings.providerType) {
                    ForEach(EmailProviderType.allCases, id: \.self) { provider in
                        Text(provider.rawValue).tag(provider)
                    }
                }
                .pickerStyle(.segmented)

                if viewModel.settings.providerType == .gmail {
                    HStack {
                        Text("Status")
                        Spacer()
                        if viewModel.isGmailConnected {
                            Label(viewModel.connectedEmail ?? viewModel.settings.gmailAddress, systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            Label("Signed out", systemImage: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack {
                        if viewModel.isGmailConnected {
                            Button("Sign Out", role: .destructive) {
                                Task { await viewModel.disconnectGmail() }
                            }
                        } else {
                            Button("Login with Google") {
                                if viewModel.settings.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    showOAuthSetup = true
                                } else {
                                    Task { await viewModel.connectGmail() }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(viewModel.isBusy)
                        }
                    }
                } else {
                    TextField("Email Address", text: $viewModel.settings.imapConfig.email, prompt: Text("you@example.com"))
                    TextField("Username (optional)", text: $viewModel.settings.imapConfig.username, prompt: Text("Defaults to email address"))
                    SecureField("Password / App Password", text: $viewModel.imapPassword)

                    HStack {
                        Text("Presets:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Gmail") {
                            viewModel.settings.imapConfig.imapHost = "imap.gmail.com"
                            viewModel.settings.imapConfig.imapPort = 993
                            viewModel.settings.imapConfig.imapUseTLS = true
                            viewModel.settings.imapConfig.smtpHost = "smtp.gmail.com"
                            viewModel.settings.imapConfig.smtpPort = 465
                            viewModel.settings.imapConfig.smtpUseTLS = true
                        }
                        Button("iCloud") {
                            viewModel.settings.imapConfig.imapHost = "imap.mail.me.com"
                            viewModel.settings.imapConfig.imapPort = 993
                            viewModel.settings.imapConfig.imapUseTLS = true
                            viewModel.settings.imapConfig.smtpHost = "smtp.mail.me.com"
                            viewModel.settings.imapConfig.smtpPort = 587
                            viewModel.settings.imapConfig.smtpUseTLS = true
                        }
                        Button("Fastmail") {
                            viewModel.settings.imapConfig.imapHost = "imap.fastmail.com"
                            viewModel.settings.imapConfig.imapPort = 993
                            viewModel.settings.imapConfig.imapUseTLS = true
                            viewModel.settings.imapConfig.smtpHost = "smtp.fastmail.com"
                            viewModel.settings.imapConfig.smtpPort = 465
                            viewModel.settings.imapConfig.smtpUseTLS = true
                        }
                        Button("Yahoo") {
                            viewModel.settings.imapConfig.imapHost = "imap.mail.yahoo.com"
                            viewModel.settings.imapConfig.imapPort = 993
                            viewModel.settings.imapConfig.imapUseTLS = true
                            viewModel.settings.imapConfig.smtpHost = "smtp.mail.yahoo.com"
                            viewModel.settings.imapConfig.smtpPort = 465
                            viewModel.settings.imapConfig.smtpUseTLS = true
                        }
                        Button("Outlook") {
                            viewModel.settings.imapConfig.imapHost = "outlook.office365.com"
                            viewModel.settings.imapConfig.imapPort = 993
                            viewModel.settings.imapConfig.imapUseTLS = true
                            viewModel.settings.imapConfig.smtpHost = "smtp.office365.com"
                            viewModel.settings.imapConfig.smtpPort = 587
                            viewModel.settings.imapConfig.smtpUseTLS = true
                        }
                    }
                    .controlSize(.small)

                    Text("Most providers (Gmail, iCloud, Yahoo, Fastmail) require an App Password generated in your account's security settings rather than your regular login password. Note: personal Outlook.com accounts generally disable basic IMAP passwords.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack {
                        TextField("IMAP Host", text: $viewModel.settings.imapConfig.imapHost, prompt: Text("imap.example.com"))
                        TextField("Port", value: $viewModel.settings.imapConfig.imapPort, format: .number)
                            .frame(width: 70)
                        Toggle("TLS", isOn: $viewModel.settings.imapConfig.imapUseTLS)
                    }

                    TextField("IMAP Mailbox", text: $viewModel.settings.imapConfig.mailbox, prompt: Text("INBOX"))

                    HStack {
                        TextField("SMTP Host", text: $viewModel.settings.imapConfig.smtpHost, prompt: Text("smtp.example.com"))
                        TextField("Port", value: $viewModel.settings.imapConfig.smtpPort, format: .number)
                            .frame(width: 70)
                        Toggle("TLS", isOn: $viewModel.settings.imapConfig.smtpUseTLS)
                    }

                    HStack {
                        Button {
                            Task { await viewModel.testIMAPSMTPConnection() }
                        } label: {
                            if viewModel.isBusy {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("Test IMAP & SMTP Connection")
                            }
                        }
                        .disabled(viewModel.isBusy || !viewModel.settings.imapConfig.isConfigured || viewModel.imapPassword.isEmpty)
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
