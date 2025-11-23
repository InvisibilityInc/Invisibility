//
//  LocalLLMChatView.swift
//  Invisibility
//
//  Example chat view demonstrating local LLM integration
//

import Combine
import SwiftUI

/// View model for local LLM chat
@MainActor
public final class LocalLLMChatViewModel: ObservableObject {
    // MARK: - Properties

    @Published public var messages: [ChatDisplayMessage] = []
    @Published public var inputText: String = ""
    @Published public var isGenerating: Bool = false
    @Published public var errorMessage: String?

    private var cancellables = Set<AnyCancellable>()
    private var currentStreamCancellable: AnyCancellable?

    private let manager = LocalLLMManager.shared

    // MARK: - Initialization

    public init() {}

    // MARK: - Chat Actions

    /// Send a message and get a response from the local LLM
    public func sendMessage() {
        guard !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard !isGenerating else { return }

        let userMessage = inputText
        inputText = ""
        errorMessage = nil

        // Add user message to display
        messages.append(ChatDisplayMessage(role: .user, content: userMessage))

        // Prepare messages for LLM
        let llmMessages = messages.map { msg in
            LocalLLMMessage(
                role: msg.role == .user ? .user : (msg.role == .assistant ? .assistant : .system),
                content: msg.content
            )
        }

        // Add placeholder for assistant response
        let assistantIndex = messages.count
        messages.append(ChatDisplayMessage(role: .assistant, content: ""))

        isGenerating = true

        // Start streaming response
        currentStreamCancellable = manager.chat(messages: llmMessages)
            .receive(on: DispatchQueue.main)
            .sink(
                receiveCompletion: { [weak self] completion in
                    self?.isGenerating = false

                    switch completion {
                    case .finished:
                        break
                    case let .failure(error):
                        self?.errorMessage = error.localizedDescription
                        // Remove empty assistant message on error
                        if self?.messages[assistantIndex].content.isEmpty == true {
                            self?.messages.remove(at: assistantIndex)
                        }
                    }
                },
                receiveValue: { [weak self] chunk in
                    guard let self = self else { return }

                    // Append content to assistant message
                    if assistantIndex < self.messages.count {
                        self.messages[assistantIndex].content += chunk.content
                    }
                }
            )
    }

    /// Stop the current generation
    public func stopGeneration() {
        currentStreamCancellable?.cancel()
        currentStreamCancellable = nil
        manager.cancelAllRequests()
        isGenerating = false
    }

    /// Clear the chat history
    public func clearChat() {
        stopGeneration()
        messages.removeAll()
        errorMessage = nil
    }

    /// Add a system message
    public func setSystemPrompt(_ prompt: String) {
        // Remove existing system message if any
        messages.removeAll { $0.role == .system }

        // Add new system message at the beginning
        if !prompt.isEmpty {
            messages.insert(ChatDisplayMessage(role: .system, content: prompt), at: 0)
        }
    }
}

/// Display message for chat UI
public struct ChatDisplayMessage: Identifiable {
    public let id = UUID()
    public var role: ChatRole
    public var content: String

    public enum ChatRole {
        case system
        case user
        case assistant
    }
}

// MARK: - Chat View

/// Example chat view using local LLM
public struct LocalLLMChatView: View {
    @StateObject private var viewModel = LocalLLMChatViewModel()
    @StateObject private var manager = LocalLLMManager.shared

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            headerView

            Divider()

            // Messages
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(viewModel.messages) { message in
                            messageView(message)
                        }

                        // Error message
                        if let error = viewModel.errorMessage {
                            Text(error)
                                .font(.caption)
                                .foregroundColor(.red)
                                .padding()
                        }
                    }
                    .padding()
                }
                .onChange(of: viewModel.messages.count) { _, _ in
                    if let lastMessage = viewModel.messages.last {
                        withAnimation {
                            proxy.scrollTo(lastMessage.id, anchor: .bottom)
                        }
                    }
                }
            }

            Divider()

            // Input area
            inputView
        }
    }

    // MARK: - Header

    @ViewBuilder
    private var headerView: some View {
        HStack {
            LocalLLMStatusBadge()

            Spacer()

            LocalLLMModelPicker()

            Spacer()

            Button(action: viewModel.clearChat) {
                Image(systemName: "trash")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .help("Clear chat")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: - Message View

    @ViewBuilder
    private func messageView(_ message: ChatDisplayMessage) -> some View {
        HStack(alignment: .top, spacing: 8) {
            // Avatar
            Circle()
                .fill(avatarColor(for: message.role))
                .frame(width: 24, height: 24)
                .overlay(
                    Image(systemName: avatarIcon(for: message.role))
                        .font(.caption)
                        .foregroundColor(.white)
                )

            // Content
            VStack(alignment: .leading, spacing: 4) {
                Text(roleName(for: message.role))
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.secondary)

                if message.content.isEmpty && message.role == .assistant {
                    // Loading indicator
                    HStack(spacing: 4) {
                        ForEach(0 ..< 3) { i in
                            Circle()
                                .fill(Color.secondary)
                                .frame(width: 6, height: 6)
                                .opacity(0.5)
                        }
                    }
                } else {
                    Text(message.content)
                        .textSelection(.enabled)
                }
            }

            Spacer()
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(backgroundColor(for: message.role))
        )
        .id(message.id)
    }

    // MARK: - Input View

    @ViewBuilder
    private var inputView: some View {
        HStack(spacing: 8) {
            TextField("Message...", text: $viewModel.inputText, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1 ... 5)
                .onSubmit {
                    if !viewModel.isGenerating {
                        viewModel.sendMessage()
                    }
                }

            if viewModel.isGenerating {
                Button(action: viewModel.stopGeneration) {
                    Image(systemName: "stop.fill")
                        .foregroundColor(.red)
                }
                .buttonStyle(.borderless)
                .help("Stop generation")
            } else {
                Button(action: viewModel.sendMessage) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundColor(
                            viewModel.inputText.isEmpty ? .secondary : .accentColor
                        )
                }
                .buttonStyle(.borderless)
                .disabled(viewModel.inputText.isEmpty || !manager.isLocalLLMAvailable)
                .help("Send message")
            }
        }
        .padding()
        .background(Color(NSColor.controlBackgroundColor))
    }

    // MARK: - Helpers

    private func avatarColor(for role: ChatDisplayMessage.ChatRole) -> Color {
        switch role {
        case .system: return .orange
        case .user: return .blue
        case .assistant: return .green
        }
    }

    private func avatarIcon(for role: ChatDisplayMessage.ChatRole) -> String {
        switch role {
        case .system: return "gearshape"
        case .user: return "person"
        case .assistant: return "cpu"
        }
    }

    private func roleName(for role: ChatDisplayMessage.ChatRole) -> String {
        switch role {
        case .system: return "System"
        case .user: return "You"
        case .assistant: return manager.selectedModel?.name ?? "Assistant"
        }
    }

    private func backgroundColor(for role: ChatDisplayMessage.ChatRole) -> Color {
        switch role {
        case .system: return Color.orange.opacity(0.1)
        case .user: return Color.blue.opacity(0.1)
        case .assistant: return Color.green.opacity(0.1)
        }
    }
}

// MARK: - Preview

#if DEBUG
    struct LocalLLMChatView_Previews: PreviewProvider {
        static var previews: some View {
            LocalLLMChatView()
                .frame(width: 400, height: 600)
        }
    }
#endif
