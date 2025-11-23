//
//  LocalLLMSettingsView.swift
//  Invisibility
//
//  SwiftUI settings view for local LLM configuration
//

import SwiftUI

/// Settings view for configuring local LLM providers
public struct LocalLLMSettingsView: View {
    @StateObject private var manager = LocalLLMManager.shared

    @State private var ollamaHost: String = "localhost"
    @State private var ollamaPort: String = "11434"
    @State private var ollamaEnabled: Bool = false

    @State private var lmStudioHost: String = "localhost"
    @State private var lmStudioPort: String = "1234"
    @State private var lmStudioEnabled: Bool = false

    @State private var isRefreshing: Bool = false

    public init() {}

    public var body: some View {
        Form {
            // Header
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "desktopcomputer")
                            .font(.title2)
                            .foregroundColor(.accentColor)
                        Text("Local LLM")
                            .font(.headline)
                    }

                    Text("Run AI models locally on your machine using Ollama or LM Studio. No internet connection or API keys required.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 4)
            }

            // Ollama Section
            Section {
                ollamaSettingsView
            } header: {
                HStack {
                    Image(systemName: "server.rack")
                    Text("Ollama")
                }
            } footer: {
                Text("Default: localhost:11434. Install Ollama from ollama.ai")
            }

            // LM Studio Section
            Section {
                lmStudioSettingsView
            } header: {
                HStack {
                    Image(systemName: "desktopcomputer")
                    Text("LM Studio")
                }
            } footer: {
                Text("Default: localhost:1234. Start the local server in LM Studio first.")
            }

            // Model Selection
            if !manager.allAvailableModels.isEmpty {
                Section {
                    modelSelectionView
                } header: {
                    Text("Model Selection")
                }
            }

            // Actions
            Section {
                Button(action: refreshConnections) {
                    HStack {
                        if isRefreshing {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("Refresh Connections")
                    }
                }
                .disabled(isRefreshing)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            loadCurrentSettings()
        }
    }

    // MARK: - Ollama Settings

    @ViewBuilder
    private var ollamaSettingsView: some View {
        Toggle(isOn: $ollamaEnabled) {
            Text("Enable Ollama")
        }
        .onChange(of: ollamaEnabled) { _, newValue in
            updateOllamaConfig()
        }

        if ollamaEnabled {
            HStack {
                Text("Host")
                    .frame(width: 50, alignment: .leading)
                TextField("localhost", text: $ollamaHost)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: ollamaHost) { _, _ in
                        updateOllamaConfig()
                    }
            }

            HStack {
                Text("Port")
                    .frame(width: 50, alignment: .leading)
                TextField("11434", text: $ollamaPort)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
                    .onChange(of: ollamaPort) { _, _ in
                        updateOllamaConfig()
                    }
                Spacer()
            }

            // Connection status
            connectionStatusRow(
                status: manager.ollamaProvider.connectionStatus,
                modelCount: manager.ollamaProvider.availableModels.count
            )
        }
    }

    // MARK: - LM Studio Settings

    @ViewBuilder
    private var lmStudioSettingsView: some View {
        Toggle(isOn: $lmStudioEnabled) {
            Text("Enable LM Studio")
        }
        .onChange(of: lmStudioEnabled) { _, newValue in
            updateLMStudioConfig()
        }

        if lmStudioEnabled {
            HStack {
                Text("Host")
                    .frame(width: 50, alignment: .leading)
                TextField("localhost", text: $lmStudioHost)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: lmStudioHost) { _, _ in
                        updateLMStudioConfig()
                    }
            }

            HStack {
                Text("Port")
                    .frame(width: 50, alignment: .leading)
                TextField("1234", text: $lmStudioPort)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
                    .onChange(of: lmStudioPort) { _, _ in
                        updateLMStudioConfig()
                    }
                Spacer()
            }

            // Connection status
            connectionStatusRow(
                status: manager.lmStudioProvider.connectionStatus,
                modelCount: manager.lmStudioProvider.availableModels.count
            )
        }
    }

    // MARK: - Model Selection

    @ViewBuilder
    private var modelSelectionView: some View {
        Picker("Active Model", selection: $manager.selectedModelId) {
            Text("None").tag(nil as String?)

            if !manager.ollamaProvider.availableModels.isEmpty {
                Section(header: Text("Ollama")) {
                    ForEach(manager.ollamaProvider.availableModels) { model in
                        modelRow(model).tag(model.id as String?)
                    }
                }
            }

            if !manager.lmStudioProvider.availableModels.isEmpty {
                Section(header: Text("LM Studio")) {
                    ForEach(manager.lmStudioProvider.availableModels) { model in
                        modelRow(model).tag(model.id as String?)
                    }
                }
            }
        }
        .onChange(of: manager.selectedModelId) { _, newValue in
            if let modelId = newValue,
               let model = manager.allAvailableModels.first(where: { $0.id == modelId })
            {
                manager.activeProviderType = model.provider
            }
        }

        if let model = manager.selectedModel {
            VStack(alignment: .leading, spacing: 4) {
                Text("Selected: \(model.name)")
                    .font(.caption)
                    .foregroundColor(.primary)

                if let details = model.details {
                    if let paramSize = details.parameterSize {
                        Text("Parameters: \(paramSize)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    if let quant = details.quantizationLevel {
                        Text("Quantization: \(quant)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }

                Text("Size: \(model.sizeString)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - Helper Views

    @ViewBuilder
    private func connectionStatusRow(status: LocalLLMConnectionStatus, modelCount: Int) -> some View {
        HStack {
            Circle()
                .fill(statusColor(for: status))
                .frame(width: 8, height: 8)

            Text(status.statusText)
                .font(.caption)
                .foregroundColor(.secondary)

            Spacer()

            if status.isConnected {
                Text("\(modelCount) models")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder
    private func modelRow(_ model: LocalLLMModel) -> some View {
        HStack {
            Text(model.name)
            Spacer()
            Text(model.sizeString)
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private func statusColor(for status: LocalLLMConnectionStatus) -> Color {
        switch status {
        case .disconnected: return .gray
        case .connecting: return .yellow
        case .connected: return .green
        case .error: return .red
        }
    }

    // MARK: - Actions

    private func loadCurrentSettings() {
        let ollamaConfig = manager.ollamaProvider.configuration
        ollamaHost = ollamaConfig.host
        ollamaPort = String(ollamaConfig.port)
        ollamaEnabled = ollamaConfig.isEnabled

        let lmStudioConfig = manager.lmStudioProvider.configuration
        lmStudioHost = lmStudioConfig.host
        lmStudioPort = String(lmStudioConfig.port)
        lmStudioEnabled = lmStudioConfig.isEnabled
    }

    private func updateOllamaConfig() {
        let config = LocalLLMConfiguration(
            host: ollamaHost.isEmpty ? "localhost" : ollamaHost,
            port: Int(ollamaPort) ?? 11434,
            isEnabled: ollamaEnabled
        )
        manager.updateOllamaConfiguration(config)
    }

    private func updateLMStudioConfig() {
        let config = LocalLLMConfiguration(
            host: lmStudioHost.isEmpty ? "localhost" : lmStudioHost,
            port: Int(lmStudioPort) ?? 1234,
            isEnabled: lmStudioEnabled
        )
        manager.updateLMStudioConfiguration(config)
    }

    private func refreshConnections() {
        isRefreshing = true
        Task {
            await manager.refreshConnections()
            await MainActor.run {
                isRefreshing = false
            }
        }
    }
}

// MARK: - Model Picker View

/// A compact model picker for use in chat interface
public struct LocalLLMModelPicker: View {
    @StateObject private var manager = LocalLLMManager.shared

    public init() {}

    public var body: some View {
        if manager.isAnyProviderConnected {
            Menu {
                ForEach(manager.allAvailableModels) { model in
                    Button(action: {
                        manager.selectedModelId = model.id
                        manager.activeProviderType = model.provider
                    }) {
                        HStack {
                            Text(model.name)
                            if model.id == manager.selectedModelId {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "desktopcomputer")
                        .font(.caption)

                    if let model = manager.selectedModel {
                        Text(model.name)
                            .font(.caption)
                            .lineLimit(1)
                    } else {
                        Text("Local")
                            .font(.caption)
                    }

                    Image(systemName: "chevron.down")
                        .font(.caption2)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.1))
                .cornerRadius(6)
            }
        }
    }
}

// MARK: - Connection Status Badge

/// A small badge showing local LLM connection status
public struct LocalLLMStatusBadge: View {
    @StateObject private var manager = LocalLLMManager.shared

    public init() {}

    public var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(manager.isAnyProviderConnected ? Color.green : Color.gray)
                .frame(width: 6, height: 6)

            Text(manager.isAnyProviderConnected ? "Local LLM" : "Offline")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }
}

// MARK: - Preview

#if DEBUG
    struct LocalLLMSettingsView_Previews: PreviewProvider {
        static var previews: some View {
            LocalLLMSettingsView()
                .frame(width: 400, height: 600)
        }
    }
#endif
