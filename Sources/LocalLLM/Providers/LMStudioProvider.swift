//
//  LMStudioProvider.swift
//  Invisibility
//
//  LM Studio provider implementation using OpenAI-compatible API
//

import Alamofire
import Combine
import Foundation
import os

/// Provider for LM Studio - local LLM server with OpenAI-compatible API
public final class LMStudioProvider: BaseLocalLLMProvider {
    // MARK: - Properties

    private let logger = Logger(subsystem: "Invisibility", category: "LMStudioProvider")
    private let session: Session
    private var streamRequest: DataStreamRequest?

    // MARK: - Initialization

    public init(configuration: LocalLLMConfiguration? = nil) {
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.timeoutIntervalForRequest = 300 // 5 minutes for long generations
        sessionConfig.timeoutIntervalForResource = 600
        self.session = Session(configuration: sessionConfig)

        super.init(providerType: .lmStudio, configuration: configuration)
    }

    // MARK: - Connection

    public override func checkConnection() async -> Bool {
        updateConnectionStatus(.connecting)

        let url = configuration.baseURL.appendingPathComponent("v1/models")
        logger.debug("Checking LM Studio connection at \(url.absoluteString)")

        do {
            let request = session.request(url).validate()
            let _ = try await request.serializingData().value

            updateConnectionStatus(.connected)
            logger.info("LM Studio is reachable")

            // Fetch models on successful connection
            Task {
                _ = try? await fetchModels()
            }

            return true
        } catch {
            logger.error("LM Studio connection check failed: \(error.localizedDescription)")
            updateConnectionStatus(.error(error.localizedDescription))
            return false
        }
    }

    // MARK: - Models

    public override func fetchModels() async throws -> [LocalLLMModel] {
        let url = configuration.baseURL.appendingPathComponent("v1/models")
        logger.debug("Fetching LM Studio models from \(url.absoluteString)")

        do {
            let request = session.request(url).validate()
            let response = try await request.serializingDecodable(LMStudioModelsResponse.self).value

            let models = response.data.map { model in
                LocalLLMModel(
                    id: model.id,
                    name: model.id,
                    provider: .lmStudio,
                    size: nil,
                    modifiedAt: model.created != nil ? Date(timeIntervalSince1970: TimeInterval(model.created!)) : nil,
                    digest: nil,
                    details: nil
                )
            }

            updateAvailableModels(models)
            logger.info("Fetched \(models.count) LM Studio models")
            return models
        } catch {
            logger.error("Failed to fetch LM Studio models: \(error.localizedDescription)")
            throw LocalLLMError.connectionFailed(error.localizedDescription)
        }
    }

    // MARK: - Chat

    public override func chat(request: LocalLLMChatRequest) -> AnyPublisher<LocalLLMChatResponseChunk, Error> {
        let subject = PassthroughSubject<LocalLLMChatResponseChunk, Error>()

        let url = configuration.baseURL.appendingPathComponent("v1/chat/completions")
        logger.debug("Starting LM Studio chat with model: \(request.model)")

        // Build OpenAI-compatible request body
        let body = LMStudioChatRequest(
            model: request.model,
            messages: request.messages.map { msg in
                LMStudioMessage(
                    role: msg.role.rawValue,
                    content: msg.content
                )
            },
            temperature: request.options.temperature,
            topP: request.options.topP,
            maxTokens: request.options.maxTokens,
            stream: request.stream,
            stop: request.options.stop,
            frequencyPenalty: nil,
            presencePenalty: nil
        )

        do {
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            let bodyData = try encoder.encode(body)

            var urlRequest = URLRequest(url: url)
            urlRequest.httpMethod = "POST"
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlRequest.httpBody = bodyData
            urlRequest.timeoutInterval = 300

            if request.stream {
                // Streaming request (Server-Sent Events format)
                streamRequest = session.streamRequest(urlRequest).validate()

                var buffer = ""

                streamRequest?.responseStream { [weak self] stream in
                    switch stream.event {
                    case let .stream(result):
                        switch result {
                        case let .success(data):
                            guard let text = String(data: data, encoding: .utf8) else { return }
                            buffer += text

                            // Parse SSE events
                            let lines = buffer.components(separatedBy: "\n")
                            var processedUpTo = 0

                            for (index, line) in lines.enumerated() {
                                if line.hasPrefix("data: ") {
                                    let jsonString = String(line.dropFirst(6))

                                    // Check for stream end
                                    if jsonString.trimmingCharacters(in: .whitespaces) == "[DONE]" {
                                        let chunk = LocalLLMChatResponseChunk(
                                            content: "",
                                            done: true,
                                            model: request.model
                                        )
                                        subject.send(chunk)
                                        self?.logger.debug("LM Studio stream completed")
                                        processedUpTo = index + 1
                                        continue
                                    }

                                    // Try to parse JSON
                                    if let jsonData = jsonString.data(using: .utf8) {
                                        do {
                                            let decoder = JSONDecoder()
                                            decoder.keyDecodingStrategy = .convertFromSnakeCase
                                            let response = try decoder.decode(LMStudioStreamResponse.self, from: jsonData)

                                            if let choice = response.choices.first,
                                               let content = choice.delta?.content
                                            {
                                                let chunk = LocalLLMChatResponseChunk(
                                                    content: content,
                                                    done: choice.finishReason != nil,
                                                    model: response.model
                                                )
                                                subject.send(chunk)
                                            }
                                            processedUpTo = index + 1
                                        } catch {
                                            // Incomplete JSON, wait for more data
                                            break
                                        }
                                    }
                                } else if line.isEmpty || line.hasPrefix(":") {
                                    // Empty line or comment, skip
                                    processedUpTo = index + 1
                                }
                            }

                            // Keep unprocessed data in buffer
                            if processedUpTo > 0 {
                                buffer = lines.dropFirst(processedUpTo).joined(separator: "\n")
                            }

                        case let .failure(error):
                            self?.logger.error("LM Studio stream error: \(error.localizedDescription)")
                            subject.send(completion: .failure(LocalLLMError.streamingError(error.localizedDescription)))
                        }

                    case .complete:
                        subject.send(completion: .finished)
                    }
                }
            } else {
                // Non-streaming request
                Task {
                    do {
                        let decoder = JSONDecoder()
                        decoder.keyDecodingStrategy = .convertFromSnakeCase

                        let dataRequest = self.session.request(urlRequest).validate()
                        let response = try await dataRequest.serializingDecodable(
                            LMStudioChatResponse.self,
                            decoder: decoder
                        ).value

                        if let choice = response.choices.first {
                            let chunk = LocalLLMChatResponseChunk(
                                content: choice.message.content,
                                done: true,
                                model: response.model
                            )
                            subject.send(chunk)
                        }
                        subject.send(completion: .finished)
                    } catch {
                        self.logger.error("LM Studio request failed: \(error.localizedDescription)")
                        subject.send(completion: .failure(error))
                    }
                }
            }
        } catch {
            logger.error("Failed to encode LM Studio request: \(error.localizedDescription)")
            subject.send(completion: .failure(error))
        }

        return subject.eraseToAnyPublisher()
    }

    public override func cancelAllRequests() {
        streamRequest?.cancel()
        streamRequest = nil
        super.cancelAllRequests()
    }
}

// MARK: - LM Studio API Models (OpenAI-compatible)

/// Response from /v1/models endpoint
private struct LMStudioModelsResponse: Decodable {
    let object: String
    let data: [LMStudioModelInfo]
}

private struct LMStudioModelInfo: Decodable {
    let id: String
    let object: String?
    let created: Int?
    let ownedBy: String?

    enum CodingKeys: String, CodingKey {
        case id
        case object
        case created
        case ownedBy = "owned_by"
    }
}

/// Request body for /v1/chat/completions
private struct LMStudioChatRequest: Encodable {
    let model: String
    let messages: [LMStudioMessage]
    let temperature: Double?
    let topP: Double?
    let maxTokens: Int?
    let stream: Bool
    let stop: [String]?
    let frequencyPenalty: Double?
    let presencePenalty: Double?

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case temperature
        case topP = "top_p"
        case maxTokens = "max_tokens"
        case stream
        case stop
        case frequencyPenalty = "frequency_penalty"
        case presencePenalty = "presence_penalty"
    }
}

private struct LMStudioMessage: Encodable {
    let role: String
    let content: String
}

/// Non-streaming response from /v1/chat/completions
private struct LMStudioChatResponse: Decodable {
    let id: String
    let object: String
    let created: Int
    let model: String
    let choices: [LMStudioChoice]
    let usage: LMStudioUsage?
}

private struct LMStudioChoice: Decodable {
    let index: Int
    let message: LMStudioResponseMessage
    let finishReason: String?
}

private struct LMStudioResponseMessage: Decodable {
    let role: String
    let content: String
}

private struct LMStudioUsage: Decodable {
    let promptTokens: Int?
    let completionTokens: Int?
    let totalTokens: Int?
}

/// Streaming response chunk from /v1/chat/completions
private struct LMStudioStreamResponse: Decodable {
    let id: String
    let object: String
    let created: Int
    let model: String
    let choices: [LMStudioStreamChoice]
}

private struct LMStudioStreamChoice: Decodable {
    let index: Int
    let delta: LMStudioDelta?
    let finishReason: String?
}

private struct LMStudioDelta: Decodable {
    let role: String?
    let content: String?
}
