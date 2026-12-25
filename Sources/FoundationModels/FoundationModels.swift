// FoundationModels for Linux and Windows: Apple's on-device language model
// isn't here, so `SystemLanguageModel.default.availability` is
// `.unavailable(.deviceNotEligible)` (what a Mac without Apple Intelligence
// reports), and a session's `respond` throws the framework's own error.
// The guided-generation surface (Generable, Guide, prompts, transcripts)
// exists so code that declares it compiles.

@_exported import Foundation

public final class SystemLanguageModel: @unchecked Sendable {
    public enum Availability: Equatable, Sendable {
        public enum UnavailableReason: Equatable, Sendable { case deviceNotEligible, appleIntelligenceNotEnabled, modelNotReady }
        case available
        case unavailable(UnavailableReason)
    }
    public struct UseCase: Equatable, Sendable {
        let raw: String
        public static let general = UseCase(raw: "general"), contentTagging = UseCase(raw: "contentTagging")
    }
    public struct Guardrails: Sendable {
        public static let `default` = Guardrails()
        public static let permissiveContentTransformations = Guardrails()
    }
    public struct Adapter: Sendable {
        public init(fileURL: URL) throws { throw LanguageModelSession.GenerationError.assetsUnavailable(.init(debugDescription: "No on-device model.")) }
        public init(name: String) throws { throw LanguageModelSession.GenerationError.assetsUnavailable(.init(debugDescription: "No on-device model.")) }
    }

    public static let `default` = SystemLanguageModel()
    public let useCase: UseCase
    public init(useCase: UseCase = .general, guardrails: Guardrails = .default) { self.useCase = useCase }
    public convenience init(adapter: Adapter, guardrails: Guardrails = .default) { self.init() }

    public var availability: Availability { .unavailable(.deviceNotEligible) }
    public var isAvailable: Bool { false }
    public var supportedLanguages: Set<Locale.Language> { [] }
    public func supportsLocale(_ locale: Locale = .current) -> Bool { false }

    /// Zero while there's no model, as on a Mac whose model isn't ready.
    public var contextSize: Int { 0 }
    /// The model's name ("Core 3" on macOS 27).
    public struct Variant: Hashable, Sendable {
        public let displayName: String
    }
    public var variant: Variant { Variant(displayName: "On-device") }

    public func tokenCount(for transcript: Transcript) async throws -> Int { throw LanguageModelSession.unavailable }
    public func tokenCount(for prompt: some PromptRepresentable) async throws -> Int { throw LanguageModelSession.unavailable }

    /// The model's own failures (its files are missing or being updated).
    public struct Error: Swift.Error, LocalizedError, Sendable {
        public let debugDescription: String
        public var errorDescription: String? { "Apple Intelligence isn't available on this platform." }
    }
}

/// macOS 27's errors for any language model.
public enum LanguageModelError: Error, LocalizedError, Sendable {
    public struct Context: Sendable {
        public let debugDescription: String
        public init(debugDescription: String) { self.debugDescription = debugDescription }
    }
    case contextSizeExceeded(Context), guardrailViolation(Context), refusal(Context), unsupportedLanguageOrLocale(Context)
    case rateLimited(Context), unsupportedGuide(Context), decodingFailure(Context)
    public var errorDescription: String? { "Apple Intelligence isn't available on this platform." }
}

public protocol Tool: Sendable {
    associatedtype Arguments: ConvertibleFromGeneratedContent
    associatedtype Output: PromptRepresentable
    var name: String { get }
    var description: String { get }
    /// What the model may fill in, for guided generation.
    var parameters: GenerationSchema { get }
    var includesSchemaInInstructions: Bool { get }
    func call(arguments: Arguments) async throws -> Output
}
extension Tool {
    public var name: String { String(describing: Self.self) }
    public var includesSchemaInInstructions: Bool { true }
}
extension Tool where Arguments: Generable {
    public var parameters: GenerationSchema { Arguments.generationSchema }
}

public struct GeneratedContent: Sendable, Equatable, CustomStringConvertible {
    public let jsonString: String
    public init(json: String) throws { jsonString = json }
    public init(_ s: String) {
        jsonString = (try? JSONEncoder().encode(s)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
    init(literal: String) { jsonString = literal }
    public var description: String { jsonString }
}
extension GeneratedContent: Generable {
    public init(_ content: GeneratedContent) throws { self = content }
    public var generatedContent: GeneratedContent { self }
    public static var generationSchema: GenerationSchema { GenerationSchema() }
}
public protocol ConvertibleFromGeneratedContent { init(_ content: GeneratedContent) throws }
public protocol ConvertibleToGeneratedContent { var generatedContent: GeneratedContent { get } }
public protocol PromptRepresentable { var promptRepresentation: Prompt { get } }
public protocol InstructionsRepresentable { var instructionsRepresentation: Instructions { get } }
public protocol Generable: ConvertibleFromGeneratedContent, ConvertibleToGeneratedContent {
    static var generationSchema: GenerationSchema { get }
}
public struct GenerationSchema: Sendable {
    /// The schema's root, when it was made at run time.
    let root: DynamicGenerationSchema?
    public init() { root = nil }

    public enum SchemaError: Error, LocalizedError, Sendable {
        public struct Context: Sendable {
            public let debugDescription: String
            public init(debugDescription: String) { self.debugDescription = debugDescription }
        }
        case duplicateType(schema: String?, type: String, context: Context)
        case duplicateProperty(schema: String, property: String, context: Context)
        case emptyTypeChoices(schema: String, context: Context)
        case undefinedReferences(schema: String?, references: [String], context: Context)
        public var errorDescription: String? {
            switch self {
            case .duplicateType(_, _, let c), .duplicateProperty(_, _, let c), .emptyTypeChoices(_, let c), .undefinedReferences(_, _, let c): c.debugDescription
            }
        }
    }

    /// Checks what the framework checks: every type named once, properties
    /// unique, choices not empty, and references defined.
    public init(root: DynamicGenerationSchema, dependencies: [DynamicGenerationSchema]) throws {
        var names = Set<String>(), references = Set<String>()
        func visit(_ s: DynamicGenerationSchema) throws {
            if let n = s.name, !names.insert(n).inserted {
                throw SchemaError.duplicateType(schema: root.name, type: n, context: .init(debugDescription: "The type \(n) is defined twice."))
            }
            switch s.kind {
            case .object(let properties):
                var seen = Set<String>()
                for p in properties {
                    if !seen.insert(p.name).inserted {
                        throw SchemaError.duplicateProperty(schema: s.name ?? "", property: p.name, context: .init(debugDescription: "The property \(p.name) is defined twice."))
                    }
                    try visit(p.schema)
                }
            case .strings(let choices) where choices.isEmpty:
                throw SchemaError.emptyTypeChoices(schema: s.name ?? "", context: .init(debugDescription: "A choice needs at least one value."))
            case .anyOf(let schemas):
                if schemas.isEmpty { throw SchemaError.emptyTypeChoices(schema: s.name ?? "", context: .init(debugDescription: "A choice needs at least one value.")) }
                for choice in schemas { try visit(choice) }
            case .array(let item, _, _): try visit(item)
            case .reference(let name): references.insert(name)
            case .strings, .value: break
            }
        }
        for s in [root] + dependencies { try visit(s) }
        let missing = references.subtracting(names).sorted()
        if !missing.isEmpty {
            throw SchemaError.undefinedReferences(schema: root.name, references: missing, context: .init(debugDescription: "Undefined: \(missing.joined(separator: ", "))."))
        }
        self.root = root
    }
}

/// A schema put together while the app runs.
public struct DynamicGenerationSchema: Sendable {
    public struct Property: Sendable {
        let name: String, description: String?, schema: DynamicGenerationSchema, isOptional: Bool
        public init(name: String, description: String? = nil, schema: DynamicGenerationSchema, isOptional: Bool = false) {
            self.name = name
            self.description = description
            self.schema = schema
            self.isOptional = isOptional
        }
    }
    indirect enum Kind: Sendable {
        case object([Property]), strings([String]), anyOf([DynamicGenerationSchema])
        case array(DynamicGenerationSchema, minimum: Int?, maximum: Int?), value(String), reference(String)
    }
    let name: String?
    let description: String?
    let kind: Kind

    public init(name: String, description: String? = nil, properties: [Property]) {
        self.name = name; self.description = description; kind = .object(properties)
    }
    public init(name: String, description: String? = nil, anyOf choices: [DynamicGenerationSchema]) {
        self.name = name; self.description = description; kind = .anyOf(choices)
    }
    public init(name: String, description: String? = nil, anyOf choices: [String]) {
        self.name = name; self.description = description; kind = .strings(choices)
    }
    public init(arrayOf itemSchema: DynamicGenerationSchema, minimumElements: Int? = nil, maximumElements: Int? = nil) {
        name = nil; description = nil; kind = .array(itemSchema, minimum: minimumElements, maximum: maximumElements)
    }
    public init<Value: Generable>(type: Value.Type, guides: [GenerationGuide<Value>] = []) {
        name = nil; description = nil; kind = .value(String(describing: type))
    }
    public init(referenceTo name: String) { self.name = nil; description = nil; kind = .reference(name) }
}

private func decoded<T: Decodable>(_ content: GeneratedContent, as type: T.Type) throws -> T {
    try JSONDecoder().decode(type, from: Data(content.jsonString.utf8))
}
extension Bool: Generable {
    public init(_ content: GeneratedContent) throws { self = try decoded(content, as: Bool.self) }
    public var generatedContent: GeneratedContent { GeneratedContent(literal: "\(self)") }
    public static var generationSchema: GenerationSchema { GenerationSchema() }
}
extension Int: Generable {
    public init(_ content: GeneratedContent) throws { self = try decoded(content, as: Int.self) }
    public var generatedContent: GeneratedContent { GeneratedContent(literal: "\(self)") }
    public static var generationSchema: GenerationSchema { GenerationSchema() }
}
extension Double: Generable {
    public init(_ content: GeneratedContent) throws { self = try decoded(content, as: Double.self) }
    public var generatedContent: GeneratedContent { GeneratedContent(literal: "\(self)") }
    public static var generationSchema: GenerationSchema { GenerationSchema() }
}
extension String: Generable {
    public static var generationSchema: GenerationSchema { GenerationSchema() }
}
public struct GenerationGuide<Value>: Sendable {}

extension String: ConvertibleFromGeneratedContent, ConvertibleToGeneratedContent, PromptRepresentable, InstructionsRepresentable {
    public init(_ content: GeneratedContent) throws { self = (try? JSONDecoder().decode(String.self, from: Data(content.jsonString.utf8))) ?? content.jsonString }
    public var generatedContent: GeneratedContent { GeneratedContent(self) }
    public var promptRepresentation: Prompt { Prompt(self) }
    public var instructionsRepresentation: Instructions { Instructions(self) }
}

public struct Prompt: Sendable, PromptRepresentable {
    public let text: String
    public init(_ text: String) { self.text = text }
    public init(@PromptBuilder _ content: () throws -> Prompt) rethrows { self = try content() }
    public var promptRepresentation: Prompt { self }
}
@resultBuilder public enum PromptBuilder {
    public static func buildBlock(_ parts: PromptRepresentable...) -> Prompt { Prompt(parts.map(\.promptRepresentation.text).joined(separator: "\n")) }
    public static func buildExpression(_ e: PromptRepresentable) -> PromptRepresentable { e }
}
public struct Instructions: Sendable, InstructionsRepresentable {
    public let text: String
    public init(_ text: String) { self.text = text }
    public init(@InstructionsBuilder _ content: () throws -> Instructions) rethrows { self = try content() }
    public var instructionsRepresentation: Instructions { self }
}
@resultBuilder public enum InstructionsBuilder {
    public static func buildBlock(_ parts: InstructionsRepresentable...) -> Instructions {
        Instructions(parts.map(\.instructionsRepresentation.text).joined(separator: "\n"))
    }
    public static func buildExpression(_ e: InstructionsRepresentable) -> InstructionsRepresentable { e }
}

public struct GenerationOptions: Sendable {
    public enum SamplingMode: Sendable {
        case greedy
        case random(top: Int, seed: UInt64? = nil)
        case random(probabilityThreshold: Double, seed: UInt64? = nil)
    }
    public var sampling: SamplingMode?
    public var temperature: Double?
    public var maximumResponseTokens: Int?
    public init(sampling: SamplingMode? = nil, temperature: Double? = nil, maximumResponseTokens: Int? = nil) {
        self.sampling = sampling; self.temperature = temperature; self.maximumResponseTokens = maximumResponseTokens
    }
}

/// A session's conversation: a collection of its entries.
public struct Transcript: Sendable, Equatable, RandomAccessCollection {
    public enum Entry: Sendable, Equatable, Identifiable {
        case instructions(Instructions), prompt(Prompt), toolCalls(ToolCalls), toolOutput(ToolOutput), response(Response)
        public var id: String {
            switch self {
            case .instructions(let v): v.id
            case .prompt(let v): v.id
            case .toolCalls(let v): v.id
            case .toolOutput(let v): v.id
            case .response(let v): v.id
            }
        }
    }
    public enum Segment: Sendable, Equatable, Identifiable {
        case text(TextSegment), structure(StructuredSegment)
        public var id: String {
            switch self {
            case .text(let v): v.id
            case .structure(let v): v.id
            }
        }
    }
    public struct TextSegment: Sendable, Equatable, Identifiable {
        public var id: String
        public var content: String
        public init(id: String = UUID().uuidString, content: String) { self.id = id; self.content = content }
    }
    public struct StructuredSegment: Sendable, Equatable, Identifiable {
        public var id: String
        public var source: String
        public var content: GeneratedContent
        public init(id: String = UUID().uuidString, source: String, content: GeneratedContent) { self.id = id; self.source = source; self.content = content }
    }
    public struct ToolDefinition: Sendable, Equatable {
        public var name: String
        public var description: String
        public init(name: String, description: String, parameters: GenerationSchema) { self.name = name; self.description = description }
        public init(tool: some Tool) { name = tool.name; description = tool.description }
    }
    public struct Instructions: Sendable, Equatable, Identifiable {
        public var id: String
        public var segments: [Segment]
        public var toolDefinitions: [ToolDefinition]
        public init(id: String = UUID().uuidString, segments: [Segment], toolDefinitions: [ToolDefinition]) {
            self.id = id; self.segments = segments; self.toolDefinitions = toolDefinitions
        }
    }
    public struct Prompt: Sendable, Equatable, Identifiable {
        public var id: String
        public var segments: [Segment]
        public init(id: String = UUID().uuidString, segments: [Segment]) { self.id = id; self.segments = segments }
    }
    public struct Response: Sendable, Equatable, Identifiable {
        public var id: String
        public var assetIDs: [String]
        public var segments: [Segment]
        public init(id: String = UUID().uuidString, assetIDs: [String], segments: [Segment]) { self.id = id; self.assetIDs = assetIDs; self.segments = segments }
    }
    public struct ToolCall: Sendable, Equatable, Identifiable {
        public var id: String
        public var toolName: String
        public var arguments: GeneratedContent
        public init(id: String, toolName: String, arguments: GeneratedContent) { self.id = id; self.toolName = toolName; self.arguments = arguments }
    }
    public struct ToolCalls: Sendable, Equatable, Identifiable, RandomAccessCollection {
        public var id: String
        let calls: [ToolCall]
        public init(id: String = UUID().uuidString, _ calls: some Sequence<ToolCall>) { self.id = id; self.calls = Array(calls) }
        public var startIndex: Int { calls.startIndex }
        public var endIndex: Int { calls.endIndex }
        public subscript(position: Int) -> ToolCall { calls[position] }
    }
    public struct ToolOutput: Sendable, Equatable, Identifiable {
        public var id: String
        public var toolName: String
        public var segments: [Segment]
        public init(id: String, toolName: String, segments: [Segment]) { self.id = id; self.toolName = toolName; self.segments = segments }
    }

    let entries: [Entry]
    public init(entries: some Sequence<Entry> = []) { self.entries = Array(entries) }
    public var startIndex: Int { entries.startIndex }
    public var endIndex: Int { entries.endIndex }
    public subscript(index: Int) -> Entry { entries[index] }

    /// The transcript a new session starts with.
    init(instructions: String?, tools: [any Tool]) {
        entries = instructions == nil && tools.isEmpty ? [] : [.instructions(Instructions(
            segments: instructions.map { [.text(TextSegment(content: $0))] } ?? [],
            toolDefinitions: tools.map { ToolDefinition(name: $0.name, description: $0.description, parameters: $0.parameters) }))]
    }
}

public final class LanguageModelSession: @unchecked Sendable {
    public enum GenerationError: Error, LocalizedError, Sendable {
        public struct Context: Sendable {
            public let debugDescription: String
            public init(debugDescription: String) { self.debugDescription = debugDescription }
        }
        case exceededContextWindowSize(Context), assetsUnavailable(Context), guardrailViolation(Context), unsupportedGuide(Context)
        case unsupportedLanguageOrLocale(Context), decodingFailure(Context), rateLimited(Context), concurrentRequests(Context), refusal(Refusal, Context)
        public struct Refusal: Sendable {
            public init(transcriptEntries: [Transcript.Entry]) {}
        }
        public var errorDescription: String? { "Apple Intelligence isn't available on this platform." }
    }
    public struct Response<Content>: Sendable where Content: Sendable {
        public let content: Content
        public let transcriptEntries: ArraySlice<Transcript.Entry>
    }
    public struct ResponseStream<Content: Sendable>: AsyncSequence, Sendable {
        /// The response so far.
        public struct Snapshot: Sendable {
            public var content: Content
            public var rawContent: GeneratedContent
        }
        public typealias Element = Snapshot
        public struct AsyncIterator: AsyncIteratorProtocol {
            public mutating func next() async throws -> Snapshot? { throw LanguageModelSession.unavailable }
        }
        public func makeAsyncIterator() -> AsyncIterator { AsyncIterator() }
        public func collect() async throws -> Response<Content> { throw LanguageModelSession.unavailable }
    }

    static let unavailable = GenerationError.assetsUnavailable(.init(debugDescription: "No on-device language model on this platform."))

    public let transcript: Transcript
    public var isResponding: Bool { false }

    public init(model: SystemLanguageModel = .default, tools: [any Tool] = [], instructions: String? = nil) {
        transcript = Transcript(instructions: instructions, tools: tools)
    }
    public init(model: SystemLanguageModel = .default, tools: [any Tool] = [], instructions: Instructions?) {
        transcript = Transcript(instructions: instructions?.text, tools: tools)
    }
    public init(model: SystemLanguageModel = .default, tools: [any Tool] = [], transcript: Transcript) { self.transcript = transcript }

    public func prewarm(promptPrefix: Prompt? = nil) {}

    public func respond(to prompt: String, options: GenerationOptions = GenerationOptions()) async throws -> Response<String> { throw Self.unavailable }
    public func respond(to prompt: Prompt, options: GenerationOptions = GenerationOptions()) async throws -> Response<String> { throw Self.unavailable }
    public func respond<Content: Generable & Sendable>(to prompt: String, generating type: Content.Type = Content.self, includeSchemaInPrompt: Bool = true,
                                                       options: GenerationOptions = GenerationOptions()) async throws -> Response<Content> { throw Self.unavailable }
    public func respond(to prompt: String, schema: GenerationSchema, includeSchemaInPrompt: Bool = true,
                        options: GenerationOptions = GenerationOptions()) async throws -> Response<GeneratedContent> { throw Self.unavailable }
    public func streamResponse(to prompt: String, options: GenerationOptions = GenerationOptions()) -> ResponseStream<String> { ResponseStream() }
    public func streamResponse(to prompt: Prompt, options: GenerationOptions = GenerationOptions()) -> ResponseStream<String> { ResponseStream() }
}
