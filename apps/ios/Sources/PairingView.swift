import SwiftUI
import UIKit

struct PairingView: View {
    @EnvironmentObject private var model: AppModel
    @State private var address: String = ""
    @State private var code: String = ""
    @State private var showHelp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 14) {
                    MoeMark(size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("MoE")
                            .font(.system(size: 34, weight: .bold, design: .serif))
                        Text("Your apps, one interface")
                            .font(.subheadline)
                            .foregroundStyle(Theme.quiet)
                    }
                }
                .padding(.top, 24)

                Text("Pair this phone")
                    .font(.title2.bold())
                Text("On your computer, open MoE, go to Settings, and choose Pair a phone. Type the address and the code it shows.")
                    .foregroundStyle(Theme.quiet)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Address")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.quiet)
                    TextField("your-machine.tailnet.ts.net:8443", text: $address)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .moeField()
                        .accessibilityIdentifier("pair-address")
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Pairing code")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.quiet)
                    HStack {
                        TextField("ABCD-2345", text: $code)
                            .textContentType(.oneTimeCode)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.system(.title3, design: .monospaced))
                            .moeField()
                            .accessibilityIdentifier("pair-code")
                        Button("Paste") {
                            if let value = UIPasteboard.general.string {
                                code = value.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(Theme.quiet)
                    }
                }

                if let error = model.lastError {
                    ErrorBanner(message: error)
                }

                Button {
                    Task { await model.pair(address: address, code: code) }
                } label: {
                    HStack {
                        Spacer()
                        if model.isPairing {
                            ProgressView().tint(Theme.accentInk)
                        } else {
                            Text("Pair")
                                .font(.headline)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 14)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(Theme.accentInk)
                }
                .disabled(model.isPairing || address.trimmingCharacters(in: .whitespaces).isEmpty || code.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("pair-submit")

                Button("Where do I find this?") { showHelp.toggle() }
                    .font(.subheadline)
                    .foregroundStyle(Theme.quiet)
                    .accessibilityIdentifier("pair-help")

                if showHelp {
                    Text("On the computer that runs MoE, Settings shows the address, for example https://your-machine.tailnet.ts.net:8443. Pair a phone makes a code that is valid for five minutes. MoE is reachable only over your own Tailscale network, not the public internet.")
                        .font(.footnote)
                        .foregroundStyle(Theme.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 20)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            if address.isEmpty { address = model.address }
        }
        .accessibilityIdentifier("pairing")
    }
}
