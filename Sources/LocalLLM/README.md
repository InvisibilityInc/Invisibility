# Local LLM Support for Invisibility

This module adds support for local Large Language Models using **Ollama** and **LM Studio**.

## Features

- **Ollama Support**: Connect to Ollama running locally (default: `localhost:11434`)
- **LM Studio Support**: Connect to LM Studio's local server (default: `localhost:1234`)
- **Streaming Responses**: Real-time streaming of model responses
- **Model Discovery**: Automatically fetch available models from connected servers
- **Unified Interface**: Single API for both providers
- **Settings Persistence**: Configuration saved across app launches
- **SwiftUI Components**: Ready-to-use settings and chat UI

## Architecture

```
Sources/LocalLLM/
├── Models/
│   └── LocalLLMModels.swift      # Data models, enums, errors
├── Providers/
│   ├── LocalLLMProvider.swift    # Base protocol and abstract class
│   ├── OllamaProvider.swift      # Ollama implementation
│   └── LMStudioProvider.swift    # LM Studio implementation
├── UI/
│   ├── LocalLLMSettingsView.swift # Settings UI
│   └── LocalLLMChatView.swift    # Example chat UI
├── LocalLLMManager.swift         # Central manager singleton
└── README.md                     # This file
```

## Quick Start

### 1. Add Dependencies

Add to your `Package.swift` or Xcode project:

```swift
dependencies: [
    .package(url: "https://github.com/Alamofire/Alamofire.git", from: "5.0.0"),
]
```

### 2. Enable a Provider

```swift
import LocalLLM

// Enable Ollama (run `ollama serve` first)
LocalLLMManager.shared.enableOllama()

// Or enable LM Studio (start the server in LM Studio first)
LocalLLMManager.shared.enableLMStudio()
```

### 3. Select a Model

```swift
// After connecting, select a model
if let firstModel = LocalLLMManager.shared.allAvailableModels.first {
    LocalLLMManager.shared.selectedModelId = firstModel.id
}
```

### 4. Send Chat Messages

```swift
import Combine

var cancellables = Set<AnyCancellable>()

let messages = [
    LocalLLMMessage(role: .user, content: "Hello! What is 2 + 2?")
]

LocalLLMManager.shared.chat(messages: messages)
    .sink(
        receiveCompletion: { completion in
            switch completion {
            case .finished:
                print("Stream completed")
            case .failure(let error):
                print("Error: \(error)")
            }
        },
        receiveValue: { chunk in
            print(chunk.content, terminator: "")
        }
    )
    .store(in: &cancellables)
```

## Integration Guide

### Adding to Settings

Add the settings view to your existing settings:

```swift
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            // ... other settings tabs

            LocalLLMSettingsView()
                .tabItem {
                    Label("Local LLM", systemImage: "desktopcomputer")
                }
        }
    }
}
```

### Adding Model Selector to Chat

Use the compact model picker in your chat interface:

```swift
struct ChatInputView: View {
    var body: some View {
        HStack {
            // Model selector
            LocalLLMModelPicker()

            // Your input field
            TextField("Message...", text: $message)

            // Send button
            Button("Send", action: sendMessage)
        }
    }
}
```

### Integrating with Existing Chat ViewModel

```swift
class ChatViewModel: ObservableObject {
    @Published var messages: [Message] = []
    @Published var isGenerating = false

    private var cancellables = Set<AnyCancellable>()
    private let localLLMManager = LocalLLMManager.shared

    func sendMessage(_ content: String) {
        // Check if local LLM is available and selected
        if localLLMManager.isLocalLLMAvailable {
            sendToLocalLLM(content)
        } else {
            sendToCloudProvider(content)
        }
    }

    private func sendToLocalLLM(_ content: String) {
        let llmMessages = messages.map { msg in
            LocalLLMMessage(
                role: msg.isUser ? .user : .assistant,
                content: msg.content
            )
        } + [LocalLLMMessage(role: .user, content: content)]

        isGenerating = true
        var responseText = ""

        localLLMManager.chat(messages: llmMessages)
            .receive(on: DispatchQueue.main)
            .sink(
                receiveCompletion: { [weak self] completion in
                    self?.isGenerating = false
                    if case .failure(let error) = completion {
                        // Handle error
                    }
                },
                receiveValue: { [weak self] chunk in
                    responseText += chunk.content
                    // Update UI with streaming response
                    self?.updateAssistantMessage(responseText)
                }
            )
            .store(in: &cancellables)
    }
}
```

## Provider Configuration

### Ollama

1. Install Ollama from [ollama.ai](https://ollama.ai)
2. Run `ollama serve` to start the server
3. Pull models: `ollama pull llama2` or `ollama pull mistral`
4. Default endpoint: `http://localhost:11434`

**Supported features:**
- Chat completions with streaming
- Model listing
- Vision/image support (for multimodal models)
- Custom generation parameters

### LM Studio

1. Download LM Studio from [lmstudio.ai](https://lmstudio.ai)
2. Download a model in LM Studio
3. Start the local server (menu: Local Server → Start Server)
4. Default endpoint: `http://localhost:1234`

**Supported features:**
- OpenAI-compatible chat completions
- Streaming responses
- Model listing

## API Reference

### LocalLLMManager

The central singleton for managing local LLM providers.

```swift
// Access shared instance
let manager = LocalLLMManager.shared

// Properties
manager.ollamaProvider          // OllamaProvider instance
manager.lmStudioProvider        // LMStudioProvider instance
manager.activeProviderType      // Currently active provider
manager.selectedModelId         // Currently selected model
manager.allAvailableModels      // All models from enabled providers
manager.isAnyProviderConnected  // Connection status
manager.isLocalLLMAvailable     // Ready to use

// Methods
await manager.refreshConnections()
manager.updateOllamaConfiguration(config)
manager.updateLMStudioConfiguration(config)
manager.setProviderEnabled(.ollama, enabled: true)
manager.chat(messages: messages)
manager.cancelAllRequests()
```

### LocalLLMProvider Protocol

Protocol implemented by all providers:

```swift
protocol LocalLLMProvider {
    var providerType: LocalLLMProviderType { get }
    var configuration: LocalLLMConfiguration { get set }
    var connectionStatus: LocalLLMConnectionStatus { get }
    var availableModels: [LocalLLMModel] { get }

    func checkConnection() async -> Bool
    func fetchModels() async throws -> [LocalLLMModel]
    func chat(request: LocalLLMChatRequest) -> AnyPublisher<LocalLLMChatResponseChunk, Error>
    func chatComplete(request: LocalLLMChatRequest) async throws -> String
    func cancelAllRequests()
}
```

### Data Models

```swift
// Chat message
LocalLLMMessage(
    role: .user,        // .system, .user, .assistant
    content: "Hello!",
    images: nil         // Optional base64 images for vision models
)

// Generation options
LocalLLMOptions(
    temperature: 0.7,
    topP: 0.9,
    topK: 40,
    maxTokens: nil,
    repeatPenalty: 1.1,
    seed: nil,
    stop: nil,
    numCtx: 4096
)

// Configuration
LocalLLMConfiguration(
    host: "localhost",
    port: 11434,
    isEnabled: true,
    selectedModel: "llama2"
)
```

## Error Handling

```swift
enum LocalLLMError: LocalizedError {
    case notConnected           // Provider not connected
    case connectionFailed(String)
    case modelNotFound(String)
    case streamingError(String)
    case invalidResponse
    case serverError(Int, String?)
    case timeout
    case cancelled
}
```

## Best Practices

1. **Check availability before sending**: Always check `isLocalLLMAvailable` before sending messages

2. **Handle streaming properly**: Use Combine's `sink` to handle both completion and values

3. **Cancel requests**: Call `cancelAllRequests()` when leaving a chat view

4. **Refresh connections**: Call `refreshConnections()` when the app becomes active

5. **Error handling**: Always handle errors gracefully and show user-friendly messages

## Troubleshooting

### "Not connected to local LLM server"
- Ensure Ollama or LM Studio is running
- Check the host and port settings
- Try refreshing connections

### "Model not found"
- The selected model may have been removed
- Refresh models list and select a new model

### Slow responses
- Local LLM performance depends on your hardware
- Try smaller models (e.g., 7B instead of 13B)
- Ensure you have enough RAM/VRAM

### Connection timeout
- Increase timeout in provider configuration
- Check if the model is loaded (first request may be slow)

## License

This module is part of Invisibility and follows the same license terms.
