//
//  OllamaProvider.swift
//  Invisibility
//
//  Ollama provider implementation using OllamaKit
//

import Alamofire
import Combine
import Foundation
import os

// Note: Import OllamaKit when integrating with the main project
// import OllamaKit

/// Provider for Ollama - local LLM server
public final class OllamaProvider: BaseLocalLLMProvider {
    // MARK: - Properties

    private let logger = Logger(subsystem: "Invisibility", category: "OllamaProvider")
    private let session: Session
    private var streamRequest: DataStreamRequest?

    // MARK: - Initialization

    public init(configuration: LocalLLMConfiguration? = nil) {
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.timeoutIntervalForRequest = 300 // 5 minutes for long generations
        sessionConfig.timeoutIntervalForResource = 600
        self.session = Session(configuration: sessionConfig)

        super.init(providerType: .ollama, configuration: configuration)
    }

    // MARK: - Connection

    public override func checkConnection() async -> Bool {
        updateConnectionStatus(.connecting)

        let url = configuration.baseURL
        logger.debug("Checking Ollama connection at \(url.absoluteString)")

        do {
            let request = session.request(url).validate()
            let response = try await request.serializingData().value
            _ = response

            updateConnectionStatus(.connected)
            logger.info("Ollama is reachable")

            // Fetch models on successful connection
            Task {
                _ = try? await fetchModels()
            }

            return true
        } catch {
            logger.error("Ollama connection check failed: \(error.localizedDescription)")
            updateConnectionStatus(.error(error.localizedDescription))
            return false
        }
    }

    // MARK: - Models

    public override func fetchModels() async throws -> [LocalLLMModel] {
        let url = configuration.baseURL.appendingPathComponent("api/tags")
        logger.debug("Fetching Ollama models from \(url.absoluteString)")

        do {
            let request = session.request(url).validate()
            let response = try await request.serializingDecodable(OllamaModelsResponse.self).value

            let models = response.models.map { model in
                LocalLLMModel(
                    id: model.name,
                    name: model.name,
                    provider: .ollama,
                    size: model.size,
                    modifiedAt: model.modifiedAt,
                    digest: model.digest,
                    details: LocalLLMModelDetails(
                        family: model.details?.family,
                        families: model.details?.families,
                        parameterSize: model.details?.parameterSize,
                        quantizationLevel: model.details?.quantizationLevel
                    )
                )
            }

            updateAvailableModels(models)
            logger.info("Fetched \(models.count) Ollama models")
            return models
        } catch {
            logger.error("Failed to fetch Ollama models: \(error.localizedDescription)")
            throw LocalLLMError.connectionFailed(error.localizedDescription)
        }
    }

    // MARK: - Chat

    public override func chat(request: LocalLLMChatRequest) -> AnyPublisher<LocalLLMChatResponseChunk, Error> {
        let subject = PassthroughSubject<LocalLLMChatResponseChunk, Error>()

        let url = configuration.baseURL.appendingPathComponent("api/chat")
        logger.debug("Starting Ollama chat with model: \(request.model)")

        // Build request body
        let body = OllamaChatRequest(
            model: request.model,
            messages: request.messages.map { msg in
                OllamaChatMessage(
                    role: msg.role.rawValue,
                    content: msg.content,
                    images: msg.images
                )
            },
            stream: request.stream,
            options: OllamaOptions(
                temperature: request.options.temperature,
                topP: request.options.topP,
                topK: request.options.topK,
                numPredict: request.options.maxTokens,
                repeatPenalty: request.options.repeatPenalty,
                seed: request.options.seed,
                stop: request.options.stop?.first,
                numCtx: request.options.numCtx
            )
        )

        do {
            let encoder = JSONEncoder()
            let bodyData = try encoder.encode(body)

            var urlRequest = URLRequest(url: url)
            urlRequest.httpMethod = "POST"
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlRequest.httpBody = bodyData
            urlRequest.timeoutInterval = 300

            if request.stream {
                // Streaming request
                streamRequest = session.streamRequest(urlRequest).validate()

                var buffer = Data()
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601

                streamRequest?.responseStream { [weak self] stream in
                    switch stream.event {
                    case let .stream(result):
                        switch result {
                        case let .success(data):
                            buffer.append(data)

                            // Parse JSON objects from buffer
                            while let jsonData = self?.extractNextJSON(from: &buffer) {
                                do {
                                    let response = try decoder.decode(OllamaChatResponse.self, from: jsonData)
                                    let chunk = LocalLLMChatResponseChunk(
                                        content: response.message?.content ?? "",
                                        done: response.done,
                                        model: response.model,
                                        totalDuration: response.totalDuration,
                                        evalCount: response.evalCount
                                    )
                                    subject.send(chunk)

                                    if response.done {
                                        self?.logger.debug("Ollama stream completed")
                                    }
                                } catch {
                                    self?.logger.error("Failed to decode Ollama response: \(error.localizedDescription)")
                                }
                            }

                        case let .failure(error):
                            self?.logger.error("Ollama stream error: \(error.localizedDescription)")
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
                        decoder.dateDecodingStrategy = .iso8601

                        let dataRequest = self.session.request(urlRequest).validate()
                        let response = try await dataRequest.serializingDecodable(
                            OllamaChatResponse.self,
                            decoder: decoder
                        ).value

                        let chunk = LocalLLMChatResponseChunk(
                            content: response.message?.content ?? "",
                            done: true,
                            model: response.model,
                            totalDuration: response.totalDuration,
                            evalCount: response.evalCount
                        )
                        subject.send(chunk)
                        subject.send(completion: .finished)
                    } catch {
                        self.logger.error("Ollama request failed: \(error.localizedDescription)")
                        subject.send(completion: .failure(error))
                    }
                }
            }
        } catch {
            logger.error("Failed to encode Ollama request: \(error.localizedDescription)")
            subject.send(completion: .failure(error))
        }

        return subject.eraseToAnyPublisher()
    }

    public override func cancelAllRequests() {
        streamRequest?.cancel()
        streamRequest = nil
        super.cancelAllRequests()
    }

    // MARK: - Helpers

    /// Extract next complete JSON object from buffer
    private func extractNextJSON(from buffer: inout Data) -> Data? {
        var depth = 0
        var isInsideString = false
        var isEscape = false
        var startIndex: Int?

        for (index, byte) in buffer.enumerated() {
            let character = Character(UnicodeScalar(byte))

            if isEscape {
                isEscape = false
            } else if character == "\\" {
                isEscape = true
            } else if character == "\"" {
                isInsideString.toggle()
            } else if !isInsideString {
                switch character {
                case "{":
                    if depth == 0 {
                        startIndex = index
                    }
                    depth += 1
                case "}":
                    depth -= 1
                    if depth == 0, let start = startIndex {
                        let range = start ..< buffer.index(after: index)
                        let jsonData = buffer.subdata(in: range)
                        buffer.removeSubrange(range)
                        return jsonData
                    }
                default:
                    break
                }
            }
        }

        return nil
    }
}

// MARK: - Ollama API Models

/// Response from Ollama /api/tags endpoint
private struct OllamaModelsResponse: Decodable {
    let models: [OllamaModelInfo]
}

private struct OllamaModelInfo: Decodable {
    let name: String
    let size: Int64?
    let digest: String?
    let modifiedAt: Date?
    let details: OllamaModelDetails?

    enum CodingKeys: String, CodingKey {
        case name
        case size
        case digest
        case modifiedAt = "modified_at"
        case details
    }
}

private struct OllamaModelDetails: Decodable {
    let family: String?
    let families: [String]?
    let parameterSize: String?
    let quantizationLevel: String?

    enum CodingKeys: String, CodingKey {
        case family
        case families
        case parameterSize = "parameter_size"
        case quantizationLevel = "quantization_level"
    }
}

/// Request body for Ollama /api/chat
private struct OllamaChatRequest: Encodable {
    let model: String
    let messages: [OllamaChatMessage]
    let stream: Bool
    let options: OllamaOptions?
}

private struct OllamaChatMessage: Encodable {
    let role: String
    let content: String
    let images: [String]?
}

private struct OllamaOptions: Encodable {
    let temperature: Double?
    let topP: Double?
    let topK: Int?
    let numPredict: Int?
    let repeatPenalty: Double?
    let seed: Int?
    let stop: String?
    let numCtx: Int?

    enum CodingKeys: String, CodingKey {
        case temperature
        case topP = "top_p"
        case topK = "top_k"
        case numPredict = "num_predict"
        case repeatPenalty = "repeat_penalty"
        case seed
        case stop
        case numCtx = "num_ctx"
    }
}

/// Response from Ollama /api/chat
private struct OllamaChatResponse: Decodable {
    let model: String
    let createdAt: Date?
    let message: OllamaChatResponseMessage?
    let done: Bool
    let totalDuration: Int?
    let loadDuration: Int?
    let promptEvalCount: Int?
    let promptEvalDuration: Int?
    let evalCount: Int?
    let evalDuration: Int?

    enum CodingKeys: String, CodingKey {
        case model
        case createdAt = "created_at"
        case message
        case done
        case totalDuration = "total_duration"
        case loadDuration = "load_duration"
        case promptEvalCount = "prompt_eval_count"
        case promptEvalDuration = "prompt_eval_duration"
        case evalCount = "eval_count"
        case evalDuration = "eval_duration"
    }
}

private struct OllamaChatResponseMessage: Decodable {
    let role: String
    let content: String
}
