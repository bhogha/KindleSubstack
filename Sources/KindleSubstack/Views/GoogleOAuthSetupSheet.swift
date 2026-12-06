import AppKit
import SwiftUI

struct GoogleOAuthSetupSheet: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "envelope.badge.shield.half.filled")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                Text("Connect Gmail (OAuth 2.0)")
                    .font(.title3.bold())
                Spacer()
                Button("Close") { dismiss() }
            }

            Text("Google requires a Desktop OAuth Client ID from your own Google Cloud project to access your Gmail account.")
                .font(.callout)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("1. Open Google Cloud Console and enable the **Gmail API**.")
                Text("2. Go to **APIs & Services → Credentials → Create Credentials → OAuth client ID**.")
                Text("3. Select **Desktop app** and paste the Client ID (and Client Secret if shown) below.")
            }
            .font(.caption)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))

            Button {
                if let url = URL(string: "https://console.cloud.google.com/apis/credentials") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label("Open Google Cloud Credentials", systemImage: "safari")
            }

            Divider()

            Form {
                TextField("Gmail Address", text: $viewModel.settings.gmailAddress)
                TextField(
                    "Client ID",
                    text: $viewModel.settings.googleClientID,
                    prompt: Text("123456789-xxxx.apps.googleusercontent.com")
                )
                SecureField(
                    "Client Secret (if provided)",
                    text: $viewModel.googleClientSecret,
                    prompt: Text("GOCSPX-...")
                )
            }
            .formStyle(.grouped)
            .frame(height: 150)

            if let error = viewModel.errorBanner {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button {
                    Task {
                        await viewModel.connectGmail()
                        if viewModel.isGmailConnected {
                            dismiss()
                        }
                    }
                } label: {
                    if viewModel.isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Connect Gmail")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.settings.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isBusy)
            }
        }
        .padding(20)
        .frame(width: 500)
    }
}
