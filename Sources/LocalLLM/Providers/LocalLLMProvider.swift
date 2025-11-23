//
//  LocalLLMProvider.swift
//  Invisibility
//
//  Protocol defining the interface for local LLM providers
//

import Combine
import Foundation

// MARK: - Provider Protocol

/// Protocol defining the interface for local LLM providers (Ollama, LM Studio, etc.)
public protocol LocalLLMProvider: AnyObject {
    /// The type of provider
    var providerType: LocalLLMProviderType { get }

    /// Current configuration
    var configuration: LocalLLMConfiguration { get set }

    /// Current connection status
    var connectionStatus: LocalLLMConnectionStatus { get }

    /// Publisher for connection status changes
    var connectionStatusPublisher: AnyPublisher<LocalLLMConnectionStatus, Never> { get }

    /// Available models
    var availableModels: [LocalLLMModel] { get }

    /// Publisher for available models changes
    var availableModelsPublisher: AnyPublisher<[LocalLLMModel], Never> { get }

    /// Check if the provider is reachable
    func checkConnection() async -> Bool

    /// Fetch available models from the provider
    func fetchModels() async throws -> [LocalLLMModel]

    /// Send a chat request and receive streaming responses
    func chat(request: LocalLLMChatRequest) -> AnyPublisher<LocalLLMChatResponseChunk, Error>

    /// Send a chat request and receive the complete response (non-streaming)
    func chatComplete(request: LocalLLMChatRequest) async throws -> String

    /// Cancel any ongoing requests
    func cancelAllRequests()
}

// MARK: - Base Implementation

/// Base class providing common functionality for local LLM providers
open class BaseLocalLLMProvider: LocalLLMProvider {
    // MARK: - Properties

    public let providerType: LocalLLMProviderType
    public var configuration: LocalLLMConfiguration

    @Published public private(set) var connectionStatus: LocalLLMConnectionStatus = .disconnected
    public var connectionStatusPublisher: AnyPublisher<LocalLLMConnectionStatus, Never> {
        $connectionStatus.eraseToAnyPublisher()
    }

    @Published public private(set) var availableModels: [LocalLLMModel] = []
    public var availableModelsPublisher: AnyPublisher<[LocalLLMModel], Never> {
        $availableModels.eraseToAnyPublisher()
    }

    internal var cancellables = Set<AnyCancellable>()
    internal var currentTask: Task<Void, Never>?

    // MARK: - Initialization

    public init(providerType: LocalLLMProviderType, configuration: LocalLLMConfiguration? = nil) {
        self.providerType = providerType
        self.configuration = configuration ?? LocalLLMConfiguration(
            host: providerType.defaultHost,
            port: providerType.defaultPort
        )
    }

    // MARK: - Connection

    open func checkConnection() async -> Bool {
        updateConnectionStatus(.connecting)

        let url = configuration.baseURL
        var request = URLRequest(url: url)
        request.timeoutInterval = 5.0

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            if let httpResponse = response as? HTTPURLResponse,
               (200 ... 299).contains(httpResponse.statusCode)
            {
                updateConnectionStatus(.connected)
                return true
            }
        } catch {
            updateConnectionStatus(.error(error.localizedDescription))
        }

        updateConnectionStatus(.disconnected)
        return false
    }

    internal func updateConnectionStatus(_ status: LocalLLMConnectionStatus) {
        Task { @MainActor in
            self.connectionStatus = status
        }
    }

    internal func updateAvailableModels(_ models: [LocalLLMModel]) {
        Task { @MainActor in
            self.availableModels = models
        }
    }

    // MARK: - Abstract Methods (to be overridden)

    open func fetchModels() async throws -> [LocalLLMModel] {
        fatalError("Subclasses must implement fetchModels()")
    }

    open func chat(request: LocalLLMChatRequest) -> AnyPublisher<LocalLLMChatResponseChunk, Error> {
        fatalError("Subclasses must implement chat(request:)")
    }

    open func chatComplete(request: LocalLLMChatRequest) async throws -> String {
        var result = ""

        return try await withCheckedThrowingContinuation { continuation in
            var receivedCompletion = false

            chat(request: LocalLLMChatRequest(
                model: request.model,
                messages: request.messages,
                options: request.options,
                stream: false
            ))
            .sink(
                receiveCompletion: { completion in
                    guard !receivedCompletion else { return }
                    receivedCompletion = true

                    switch completion {
                    case .finished:
                        continuation.resume(returning: result)
                    case let .failure(error):
                        continuation.resume(throwing: error)
                    }
                },
                receiveValue: { chunk in
                    result += chunk.content
                }
            )
            .store(in: &cancellables)
        }
    }

    open func cancelAllRequests() {
        currentTask?.cancel()
        cancellables.removeAll()
    }
}
