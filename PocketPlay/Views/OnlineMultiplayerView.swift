// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Settings › Online Multiplayer: the online-play server for each console that has one.
struct OnlineMultiplayerView: View {
    @AppStorage(DSOnline.serverKey) private var savedServer = ""
    @State private var confirmingReset = false
    @State private var resetFailed = false

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    WFCServerView()
                } label: {
                    LabeledContent("WFC Server", value: serverTitle)
                }
                Button("Reset Online Settings", role: .destructive) { confirmingReset = true }
            } header: {
                Text("DS")
            } footer: {
                Text("DS games that played online reach a community-run server instead. Changes apply the next time you open a DS game.")
            }
        }
        .navigationTitle("Online Multiplayer")
        .navigationBarTitleDisplayMode(.inline)
        // Picks up changed server addresses (at most once a day).
        .task { await DSOnline.refreshList() }
        .confirmationDialog("Reset Online Settings?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) {
                resetFailed = !DSOnline.reset()
                savedServer = ""
            }
        } message: {
            Text("The server goes back to \(DSOnline.popular[0].name), and the online IDs your DS games registered are forgotten. Each game makes a new one when it next connects. Your game saves aren't touched.")
        }
        .alert("Couldn't Reset", isPresented: $resetFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The DS online settings couldn't be written. Try again after closing any DS game.")
        }
    }

    private var serverTitle: String {
        let address = DSOnline.serverAddress()
        return DSOnline.server(at: address)?.name ?? address
    }
}

/// Choose WFC Server: the popular services, or any address typed in.
struct WFCServerView: View {
    @AppStorage(DSOnline.serverKey) private var savedServer = ""
    @State private var customText = ""
    @State private var showingInfo: DSOnline.Server?
    @FocusState private var customFocused: Bool

    private var current: String { DSOnline.serverAddress() }
    private var customIsValid: Bool { DSOnline.parse(customText) != nil }

    var body: some View {
        Form {
            Section {
                tip("person.2", "You can only play with people on the same server.")
                tip("wifi", "Two devices on the same Wi-Fi network may not be able to connect to each other.")
                tip("arrow.counterclockwise", "If a game can't connect after you switch servers, use Erase WFC Configuration in that game's own Wi-Fi settings, then connect again.")
            }

            Section("Popular") {
                ForEach(DSOnline.popular) { server in
                    HStack {
                        Button {
                            choose(server.address)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.name).foregroundStyle(.primary)
                                    Text(server.address).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                }
                                Spacer()
                                if current == server.address {
                                    Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Selected")
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button {
                            showingInfo = server
                        } label: {
                            Image(systemName: "info.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("About \(server.name)")
                    }
                }
            }

            Section {
                HStack {
                    TextField("e.g. 167.235.229.36", text: $customText)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .monospacedDigit()
                        .focused($customFocused)
                        .submitLabel(.done)
                        .onSubmit { if customIsValid { choose(customText) } }
                    if DSOnline.server(at: current) == nil {
                        Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Selected")
                    }
                }
                Button("Use This Server") { choose(customText) }
                    .disabled(!customIsValid || customText.trimmingCharacters(in: .whitespaces) == current)
            } header: {
                Text("Custom")
            } footer: {
                if !customText.isEmpty && !customIsValid {
                    Text("Enter an IPv4 address: four numbers from 0 to 255 separated by dots.")
                        .foregroundStyle(.red)
                } else {
                    Text("The DNS address a server's own instructions give for DS.")
                }
            }
        }
        .navigationTitle("Choose WFC Server")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if DSOnline.server(at: current) == nil { customText = current }
        }
        .sheet(item: $showingInfo) { server in
            NavigationStack {
                Form {
                    Section {
                        Text(server.about)
                        LabeledContent("DNS Address", value: server.address)
                        Link("Website", destination: server.website)
                    }
                }
                .navigationTitle(server.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showingInfo = nil } }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text).font(.subheadline)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.tint)
        }
    }

    private func choose(_ address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        guard DSOnline.parse(trimmed) != nil else { return }
        DSOnline.setServerAddress(trimmed)
        savedServer = trimmed
        customFocused = false
        if DSOnline.server(at: trimmed) != nil { customText = "" }
    }
}
