import XCTest
@testable import GameMate

/// 智谱 BigModel（GLM-4-Flash）接入：提供商枚举、URL/模型回退、Keychain 槽位、
/// 请求体清理、SSE 流式容错，以及老用户 DeepSeek 配置的向后兼容。
final class AIProviderTests: XCTestCase {

    // MARK: - 提供商与向后兼容

    func testLegacyUsersDefaultToDeepSeek() {
        XCTAssertEqual(AIProvider.defaultProvider, .deepseek)
        // 老版本 UserDefaults 没有 gm.aiProvider.v1，缺失/空/非法值都必须回到 DeepSeek
        XCTAssertEqual(AIProvider.provider(from: nil), .deepseek)
        XCTAssertEqual(AIProvider.provider(from: ""), .deepseek)
        XCTAssertEqual(AIProvider.provider(from: "openai"), .deepseek)
        XCTAssertEqual(AIProvider.provider(from: "zhipu"), .zhipu)

        // DeepSeek 的 Keychain 槽位保持原样，老用户升级后不用重填
        XCTAssertEqual(AIProvider.deepseek.keychainKey, "deepseek.apiKey")
        XCTAssertEqual(AIProvider.deepseek.baseURLString, "https://api.deepseek.com")
    }

    func testProviderKeysAreIndependent() {
        XCTAssertEqual(AIProvider.zhipu.keychainKey, "zhipu.apiKey")
        XCTAssertNotEqual(AIProvider.deepseek.keychainKey, AIProvider.zhipu.keychainKey)
    }

    // MARK: - URL 拼装

    func testChatCompletionsURLs() {
        XCTAssertEqual(
            AIProvider.deepseek.chatCompletionsURL?.absoluteString,
            "https://api.deepseek.com/chat/completions"
        )
        // 智谱 Base 自带 /v4，不能被吃掉
        XCTAssertEqual(
            AIProvider.zhipu.chatCompletionsURL?.absoluteString,
            "https://open.bigmodel.cn/api/paas/v4/chat/completions"
        )
    }

    func testURLJoinNormalizesSlashes() {
        XCTAssertEqual(
            AIProvider.join(base: "https://example.com/v4/", path: "/chat/completions")?.absoluteString,
            "https://example.com/v4/chat/completions"
        )
        XCTAssertEqual(
            AIProvider.join(base: "https://example.com/v4///", path: "///chat/completions")?.absoluteString,
            "https://example.com/v4/chat/completions"
        )
        XCTAssertNil(AIProvider.join(base: "   ", path: "chat/completions"))
    }

    // MARK: - 模型默认值与自定义回退

    func testDefaultModels() {
        XCTAssertEqual(AIProvider.deepseek.defaultModel, "deepseek-chat")
        XCTAssertEqual(AIProvider.zhipu.defaultModel, "glm-4-flash")
        XCTAssertFalse(AIProvider.deepseek.presetModels.isEmpty)
        XCTAssertTrue(AIProvider.deepseek.presetModels.contains("deepseek-chat"))
        XCTAssertTrue(AIProvider.deepseek.presetModels.contains("deepseek-reasoner"))
    }

    func testZhipuPresetsAndCustomModelFallback() {
        XCTAssertEqual(
            AIProvider.zhipu.presetModels,
            ["glm-4-flash", "glm-4-flash-250414", "glm-4.5-flash", "glm-4-air"]
        )
        XCTAssertTrue(AIProvider.zhipu.allowsCustomModel)
        XCTAssertFalse(AIProvider.deepseek.allowsCustomModel)

        // 空值/空白回退默认免费模型
        XCTAssertEqual(AIProvider.zhipu.resolveModel(nil), "glm-4-flash")
        XCTAssertEqual(AIProvider.zhipu.resolveModel("   "), "glm-4-flash")
        // 去首尾空格
        XCTAssertEqual(AIProvider.zhipu.resolveModel("  glm-4.5-flash "), "glm-4.5-flash")
        // 以后智谱上新免费模型，用户自定义的 ID 原样保留
        XCTAssertEqual(AIProvider.zhipu.resolveModel("glm-4-flash-250414"), "glm-4-flash-250414")
        XCTAssertEqual(AIProvider.zhipu.resolveModel("glm-4-flash-999999"), "glm-4-flash-999999")
    }

    func testConfigResolvesProviderModelAndURL() {
        let zhipu = AIChatConfig(provider: .zhipu, model: nil)
        XCTAssertEqual(zhipu.model, "glm-4-flash")
        XCTAssertEqual(zhipu.url?.absoluteString, "https://open.bigmodel.cn/api/paas/v4/chat/completions")
        XCTAssertEqual(zhipu.keychainKey, "zhipu.apiKey")

        let custom = AIChatConfig(provider: .zhipu, model: "glm-4-flash-250414")
        XCTAssertEqual(custom.model, "glm-4-flash-250414")

        let legacy = AIChatConfig(provider: .deepseek)
        XCTAssertEqual(legacy.model, "deepseek-chat")
        XCTAssertEqual(legacy.url?.absoluteString, "https://api.deepseek.com/chat/completions")
    }

    // MARK: - 请求体：跨厂商字段清理

    func testZhipuBodyDropsForeignFieldsAndEmptyToolCalls() {
        let messages: [[String: Any]] = [
            ["role": "system", "content": "hi", "reasoning_content": "leak", "prefix": true],
            // 空的 tool_calls 数组智谱不接受
            ["role": "assistant", "content": NSNull(), "tool_calls": []],
            // 合法的一轮工具调用（content 为 null）
            [
                "role": "assistant",
                "content": NSNull(),
                "tool_calls": [
                    [
                        "id": "call_1",
                        "type": "function",
                        "function": ["name": "get_weather", "arguments": "{}"]
                    ]
                ]
            ],
            [
                "role": "tool",
                "tool_call_id": "call_1",
                "content": "{}",
                "cache_control": ["type": "ephemeral"]
            ]
        ]

        let body = AIRequestBuilder.body(
            config: AIChatConfig(provider: .zhipu),
            messages: messages,
            tools: [],
            stream: false
        )

        XCTAssertEqual(body["model"] as? String, "glm-4-flash")
        // 空工具列表不应出现 tools / tool_choice
        XCTAssertNil(body["tools"])
        XCTAssertNil(body["tool_choice"])

        let cleaned = body["messages"] as? [[String: Any]] ?? []
        // 空的 assistant（无正文无工具调用）被丢掉
        XCTAssertEqual(cleaned.count, 3)
        for message in cleaned {
            XCTAssertNil(message["reasoning_content"])
            XCTAssertNil(message["prefix"])
            XCTAssertNil(message["cache_control"])
            if let calls = message["tool_calls"] as? [[String: Any]] {
                XCTAssertFalse(calls.isEmpty)
            }
        }
        let assistant = cleaned.first { ($0["role"] as? String) == "assistant" }
        XCTAssertNotNil(assistant)
        // 智谱用空字符串而不是 null
        XCTAssertEqual(assistant?["content"] as? String, "")
        // 工具结果保留 tool_call_id
        let tool = cleaned.first { ($0["role"] as? String) == "tool" }
        XCTAssertEqual(tool?["tool_call_id"] as? String, "call_1")
    }

    func testDeepSeekBodyKeepsBackwardsCompatibleShape() {
        let body = AIRequestBuilder.body(
            config: AIChatConfig(provider: .deepseek),
            messages: [["role": "user", "content": "hi"]],
            tools: [],
            stream: true
        )
        XCTAssertEqual(body["model"] as? String, "deepseek-chat")
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["temperature"] as? Double, 0.7)
        XCTAssertNotNil(body["messages"])
        XCTAssertNil(body["tools"])
        XCTAssertNil(body["tool_choice"])
        XCTAssertNil(body["max_tokens"])
    }

    func testBodyIncludesToolChoiceOnlyWhenToolsPresent() {
        let tools: [[String: Any]] = [
            [
                "type": "function",
                "function": [
                    "name": "get_weather",
                    "parameters": [
                        "type": "object",
                        "properties": ["city": ["type": "string"]]
                    ]
                ]
            ]
        ]
        let body = AIRequestBuilder.body(
            config: AIChatConfig(provider: .zhipu, model: "glm-4-flash"),
            messages: [["role": "user", "content": "天气"]],
            tools: tools,
            stream: true
        )
        XCTAssertEqual((body["tools"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(body["tool_choice"] as? String, "auto")
    }

    func testProbeBodyUsesTinyMaxTokens() {
        let body = AIRequestBuilder.body(
            config: AIChatConfig(provider: .zhipu),
            messages: [["role": "user", "content": "只回复两个字：可用"]],
            tools: [],
            stream: false,
            temperature: 0.1,
            maxTokens: 8
        )
        XCTAssertEqual(body["max_tokens"] as? Int, 8)
        XCTAssertNil(body["tools"])
    }

    // MARK: - 智谱 SSE 流式解码

    func testSSEDecodesContentUsageTailAndToolFragments() throws {
        var accumulator = AISSEAccumulator()

        // 空 content（智谱首块常见）
        XCTAssertEqual(
            accumulator.consume(line: #"data: {"choices":[{"index":0,"delta":{"role":"assistant","content":""}}]}"#),
            ""
        )
        // 正常正文
        XCTAssertEqual(
            accumulator.consume(line: #"data: {"choices":[{"delta":{"content":"你好"}}]}"#),
            "你好"
        )
        // tool_calls 分两片到达，第二片只有 arguments、没有 id/name/index
        XCTAssertEqual(
            accumulator.consume(line: #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","type":"function","function":{"name":"get_weather","arguments":"{\"ci"}}]}}]}"#),
            ""
        )
        XCTAssertEqual(
            accumulator.consume(line: #"data: {"choices":[{"delta":{"tool_calls":[{"function":{"arguments":"ty\":\"上海\"}"}}]}}]}"#),
            ""
        )
        // 最后一个只带 usage 的尾块：没有 choices，也不能崩
        XCTAssertEqual(
            accumulator.consume(line: #"data: {"choices":[],"usage":{"prompt_tokens":3,"completion_tokens":4}}"#),
            ""
        )
        XCTAssertEqual(
            accumulator.consume(line: #"data: {"usage":{"prompt_tokens":3,"completion_tokens":4}}"#),
            ""
        )
        // 没有 content 的空 delta
        XCTAssertEqual(
            accumulator.consume(line: #"data: {"choices":[{"delta":{"content":null}}]}"#),
            ""
        )

        XCTAssertTrue(accumulator.consume(line: "data: [DONE]").isEmpty)
        XCTAssertTrue(accumulator.sawDone)

        XCTAssertEqual(accumulator.text, "你好")
        let calls = accumulator.reply.toolCalls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.id, "call_1")
        XCTAssertEqual(calls.first?.name, "get_weather")

        let arguments = try XCTUnwrap(calls.first?.arguments.data(using: .utf8))
        let parsed = try XCTUnwrap(try JSONSerialization.jsonObject(with: arguments) as? [String: Any])
        XCTAssertEqual(parsed["city"] as? String, "上海")
    }

    func testSSEToolCallWithoutIndexGetsItsOwnBucket() {
        var accumulator = AISSEAccumulator()
        // 有些兼容实现第一片就没给 index：靠 id/name 新起一个
        accumulator.consume(line: #"data: {"choices":[{"delta":{"tool_calls":[{"id":"call_a","function":{"name":"get_weather","arguments":"{}"}}]}}]}"#)
        accumulator.consume(line: #"data: {"choices":[{"delta":{"tool_calls":[{"id":"call_b","function":{"name":"get_news","arguments":"{}"}}]}}]}"#)

        let names = Set(accumulator.reply.toolCalls.map { $0.name })
        XCTAssertEqual(names, Set(["get_weather", "get_news"]))
    }

    func testSSEContentPartsArray() {
        var accumulator = AISSEAccumulator()
        let delta = accumulator.consume(
            line: #"data: {"choices":[{"delta":{"content":[{"type":"text","text":"A"},{"type":"text","text":"B"}]}}]}"#
        )
        XCTAssertEqual(delta, "AB")
        XCTAssertEqual(accumulator.text, "AB")
    }

    func testSSEErrorPayloadIsIgnored() {
        var accumulator = AISSEAccumulator()
        XCTAssertEqual(accumulator.consume(line: #"data: {"error":{"code":"1302","message":"rate limited"}}"#), "")
        XCTAssertTrue(accumulator.reply.toolCalls.isEmpty)
        XCTAssertNil(accumulator.reply.text)
    }
}