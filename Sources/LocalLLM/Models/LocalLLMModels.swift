//
//  LocalLLMModels.swift
//  Invisibility
//
//  Created for local LLM support (Ollama & LM Studio)
//

import Foundation

// MARK: - Provider Types

/// Supported local LLM providers
public enum LocalLLMProviderType: String, CaseIterable, Codable, Identifiable {
    case ollama = "Ollama"
    case lmStudio = "LM Studio"

    public var id: String { rawValue }

    /// Default port for each provider
    public var defaultPort: Int {
        switch self {
        case .ollama: return 11434
        case .lmStudio: return 1234
        }
    }

    /// Default host
    public var defaultHost: String {
        "localhost"
    }

    /// Default base URL
    public var defaultBaseURL: URL {
        URL(string: "http://\(defaultHost):\(defaultPort)")!
    }

    /// API path for chat completions
    public var chatEndpoint: String {
        switch self {
        case .ollama: return "/api/chat"
        case .lmStudio: return "/v1/chat/completions"
        }
    }

    /// API path for listing models
    public var modelsEndpoint: String {
        switch self {
        case .ollama: return "/api/tags"
        case .lmStudio: return "/v1/models"
        }
    }

    /// Icon name for UI
    public var iconName: String {
        switch self {
        case .ollama: return "server.rack"
        case .lmStudio: return "desktopcomputer"
        }
    }
}

// MARK: - Local Model Info

/// Information about a local LLM model
public struct LocalLLMModel: Identifiable, Codable, Hashable {
    public let id: String
    public let name: String
    public let provider: LocalLLMProviderType
    public let size: Int64?
    public let modifiedAt: Date?
    public let digest: String?
    public let details: LocalLLMModelDetails?

    public init(
        id: String,
        name: String,
        provider: LocalLLMProviderType,
        size: Int64? = nil,
        modifiedAt: Date? = nil,
        digest: String? = nil,
        details: LocalLLMModelDetails? = nil
    ) {
        self.id = id
        self.name = name
        self.provider = provider
        self.size = size
        self.modifiedAt = modifiedAt
        self.digest = digest
        self.details = details
    }

    /// Human-readable size string
    public var sizeString: String {
        guard let size = size else { return "Unknown" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }
}

/// Details about a local model
public struct LocalLLMModelDetails: Codable, Hashable {
    public let family: String?
    public let families: [String]?
    public let parameterSize: String?
    public let quantizationLevel: String?

    public init(
        family: String? = nil,
        families: [String]? = nil,
        parameterSize: String? = nil,
        quantizationLevel: String? = nil
    ) {
        self.family = family
        self.families = families
        self.parameterSize = parameterSize
        self.quantizationLevel = quantizationLevel
    }
}

// MARK: - Chat Messages

/// Role for chat messages
public enum LocalLLMRole: String, Codable {
    case system
    case user
    case assistant
}

/// A chat message for local LLM
public struct LocalLLMMessage: Codable, Identifiable {
    public let id: UUID
    public let role: LocalLLMRole
    public let content: String
    public let images: [String]? // Base64 encoded images

    public init(
        id: UUID = UUID(),
        role: LocalLLMRole,
        content: String,
        images: [String]? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.images = images
    }
}

// MARK: - Chat Request/Response

/// Options for LLM generation
public struct LocalLLMOptions: Codable {
    public var temperature: Double?
    public var topP: Double?
    public var topK: Int?
    public var maxTokens: Int?
    public var repeatPenalty: Double?
    public var seed: Int?
    public var stop: [String]?
    public var numCtx: Int? // Context window size

    public init(
        temperature: Double? = 0.7,
        topP: Double? = 0.9,
        topK: Int? = 40,
        maxTokens: Int? = nil,
        repeatPenalty: Double? = 1.1,
        seed: Int? = nil,
        stop: [String]? = nil,
        numCtx: Int? = 4096
    ) {
        self.temperature = temperature
        self.topP = topP
        self.topK = topK
        self.maxTokens = maxTokens
        self.repeatPenalty = repeatPenalty
        self.seed = seed
        self.stop = stop
        self.numCtx = numCtx
    }

    public static let `default` = LocalLLMOptions()
}

/// Request for chat completion
public struct LocalLLMChatRequest {
    public let model: String
    public let messages: [LocalLLMMessage]
    public let options: LocalLLMOptions
    public let stream: Bool

    public init(
        model: String,
        messages: [LocalLLMMessage],
        options: LocalLLMOptions = .default,
        stream: Bool = true
    ) {
        self.model = model
        self.messages = messages
        self.options = options
        self.stream = stream
    }
}

/// Response chunk from streaming chat
public struct LocalLLMChatResponseChunk {
    public let content: String
    public let done: Bool
    public let model: String?
    public let totalDuration: Int?
    public let evalCount: Int?

    public init(
        content: String,
        done: Bool,
        model: String? = nil,
        totalDuration: Int? = nil,
        evalCount: Int? = nil
    ) {
        self.content = content
        self.done = done
        self.model = model
        self.totalDuration = totalDuration
        self.evalCount = evalCount
    }
}

// MARK: - Connection Status

/// Connection status for a local LLM provider
public enum LocalLLMConnectionStatus: Equatable {
    case disconnected
    case connecting
    case connected
    case error(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var statusText: String {
        switch self {
        case .disconnected:
            return "Disconnected"
        case .connecting:
            return "Connecting..."
        case .connected:
            return "Connected"
        case .error(let message):
            return "Error: \(message)"
        }
    }

    public var statusColor: String {
        switch self {
        case .disconnected: return "gray"
        case .connecting: return "yellow"
        case .connected: return "green"
        case .error: return "red"
        }
    }
}

// MARK: - Configuration

/// Configuration for a local LLM provider
public struct LocalLLMConfiguration: Codable {
    public var host: String
    public var port: Int
    public var isEnabled: Bool
    public var selectedModel: String?

    public init(
        host: String = "localhost",
        port: Int,
        isEnabled: Bool = false,
        selectedModel: String? = nil
    ) {
        self.host = host
        self.port = port
        self.isEnabled = isEnabled
        self.selectedModel = selectedModel
    }

    public var baseURL: URL {
        URL(string: "http://\(host):\(port)")!
    }
}

// MARK: - Errors

/// Errors that can occur with local LLM providers
public enum LocalLLMError: LocalizedError {
    case notConnected
    case connectionFailed(String)
    case modelNotFound(String)
    case streamingError(String)
    case invalidResponse
    case serverError(Int, String?)
    case timeout
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .notConnected:
            return "Not connected to local LLM server"
        case .connectionFailed(let reason):
            return "Connection failed: \(reason)"
        case .modelNotFound(let model):
            return "Model '\(model)' not found"
        case .streamingError(let reason):
            return "Streaming error: \(reason)"
        case .invalidResponse:
            return "Invalid response from server"
        case .serverError(let code, let message):
            return "Server error (\(code)): \(message ?? "Unknown error")"
        case .timeout:
            return "Request timed out"
        case .cancelled:
            return "Request was cancelled"
        }
    }
}
