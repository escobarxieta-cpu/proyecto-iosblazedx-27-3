import SwiftUI
import UIKit

struct LoginView: View {
    @ObservedObject var session: LicenseSession
    @Environment(\.openURL) private var openURL
    @State private var licenseKey = ""
    @FocusState private var keyFieldFocused

    var body: some View {
        ZStack {
            BlazedInterfaceBackground()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    HStack(spacing: 14) {
                        BlazedBrandArtwork(size: 78)
                        AnimatedBrandTitle(
                            title: "BLAZED X INYECTOR PREMIUM"
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 4)

                    VStack(spacing: 8) {
                        Text("Secure license access")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.68))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("ENTER YOUR KEY")
                            .font(.caption.weight(.heavy))
                            .tracking(1.1)
                            .foregroundStyle(AppTheme.glow)

                        HStack(spacing: 8) {
                            TextField("Enter your license key", text: $licenseKey)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .textFieldStyle(.plain)
                                .foregroundStyle(.white)
                                .focused($keyFieldFocused)
                                .submitLabel(.done)
                                .onSubmit { submit() }

                            PasteButton(payloadType: String.self) { pastedStrings in
                                guard let pastedKey = pastedStrings.first?.trimmingCharacters(in: .whitespacesAndNewlines),
                                      !pastedKey.isEmpty else { return }
                                licenseKey = pastedKey
                                keyFieldFocused = true
                            }
                            .labelStyle(.iconOnly)
                            .font(.system(size: 16, weight: .heavy))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(loginActionGradient, in: Circle())
                            .buttonStyle(BlazePulseButtonStyle())
                            .accessibilityLabel("Paste license key")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .background(Color.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AppTheme.glow.opacity(0.58), lineWidth: 1))
                    }

                    Button(action: submit) {
                        HStack(spacing: 10) {
                            if session.isLoading {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "lock.open.fill")
                            }
                            Text(session.isLoading ? "CONNECTING..." : "ACTIVATE KEY")
                                .font(.headline.weight(.heavy))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(
                            loginActionGradient,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AppTheme.glow.opacity(0.9), lineWidth: 1))
                    }
                    .buttonStyle(BlazePulseButtonStyle())
                    .disabled(session.isLoading)

                    VStack(spacing: 9) {
                        Text("To purchase a key, contact the creator.")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.72))
                            .multilineTextAlignment(.center)

                        Button {
                            contactCreatorOnWhatsApp()
                        } label: {
                            Label("Contact creator on WhatsApp", systemImage: "message.fill")
                                .font(.headline.weight(.heavy))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .background(
                                    loginActionGradient,
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                )
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AppTheme.glow.opacity(0.9), lineWidth: 1))
                        }
                        .buttonStyle(BlazePulseButtonStyle())
                    }

                    if let error = session.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }

                    Text("Your key is linked to this iPhone.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.46))
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 28)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
        }
        .tint(AppTheme.glow)
        .preferredColorScheme(.dark)
    }

    private var loginActionGradient: LinearGradient {
        LinearGradient(
            colors: [AppTheme.glow, Color.black.opacity(0.9)],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private func submit() {
        keyFieldFocused = false
        Task { await session.activate(key: licenseKey) }
    }

    private func contactCreatorOnWhatsApp() {
        let message = "Hola, me interesa comprar una key para el inyector. ¿Me puedes dar más información?"
        var components = URLComponents()
        components.scheme = "https"
        components.host = "wa.me"
        components.path = "/50488660226"
        components.queryItems = [URLQueryItem(name: "text", value: message)]
        guard let url = components.url else { return }
        openURL(url)
    }
}
