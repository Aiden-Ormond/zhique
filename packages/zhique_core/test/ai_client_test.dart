import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:zhique_core/zhique_core.dart';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

AiModelConfig _cfg({
  ProviderKind provider = ProviderKind.openai,
  String modelId = 'gpt-4o',
  Set<ThinkingLevel>? levels,
  bool? vision,
  bool? search,
  int maxRetries = 0,
  int timeoutMs = 5000,
}) {
  final base = ProviderTemplates.defaults(provider, modelId);
  return AiModelConfig(
    id: 'm1',
    displayName: '${provider.label} $modelId',
    provider: provider,
    baseUrl: provider.defaultBaseUrl,
    modelId: modelId,
    apiKeyRef: 'key-m1',
    timeoutMs: timeoutMs,
    maxRetries: maxRetries,
    capabilities: ModelCapabilities(
      vision: vision ?? base.vision,
      nativeSearch: search ?? base.nativeSearch,
      thinkingLevels: levels ?? base.thinkingLevels,
      jsonMode: base.jsonMode,
    ),
  );
}

AiClient _client(
  Future<http.Response> Function(http.Request) handler, {
  String key = 'sk-test-key',
  void Function(http.Request)? capture,
}) {
  return AiClient(
    httpClient: MockClient((req) {
      capture?.call(req);
      return handler(req);
    }),
    apiKeyResolver: (_) async => key,
    random: null,
  );
}

void main() {
  group('OpenAI 兼容协议', () {
    test('请求结构、鉴权头、图片编码与响应解析', () async {
      http.Request? seen;
      final client = _client((req) async {
        return _json({
            'choices': [
              {
                'message': {
                  'content': '{"ok":true}',
                  'annotations': [
                    {'url_citation': {'url': 'https://edu.example/a', 'title': '教育资料'}}
                  ],
                }
              }
            ],
            'usage': {'prompt_tokens': 12, 'completion_tokens': 34},
          });
      }, capture: (r) => seen = r);

      final resp = await client.complete(
        _cfg(),
        AiRequest(
          systemPrompt: 'sys',
          userPrompt: '题干',
          images: [AiImage(bytes: utf8.encode('fake-png'), mimeType: 'image/png')],
          jsonMode: true,
          purpose: 'test',
        ),
      );

      expect(seen, isNotNull);
      expect(seen!.url.toString(), 'https://api.openai.com/v1/chat/completions');
      expect(seen!.headers['Authorization'], 'Bearer sk-test-key');
      final body = jsonDecode(seen!.body) as Map<String, dynamic>;
      expect(body['model'], 'gpt-4o');
      expect(body['response_format'], {'type': 'json_object'});
      final messages = body['messages'] as List;
      expect(messages.first['role'], 'system');
      final content = messages.last['content'] as List;
      expect(content.first['type'], 'text');
      expect(content.last['image_url']['url'], startsWith('data:image/png;base64,'));
      expect(resp.text, '{"ok":true}');
      expect(resp.citations.single.url, 'https://edu.example/a');
      expect(resp.usage.total, 46);
    });

    test('depth thinking 映射为 reasoning_effort', () async {
      http.Request? seen;
      final client = _client((req) async => _json({'choices': [{'message': {'content': 'ok'}}]}),
          capture: (r) => seen = r);

      await client.complete(
        _cfg(modelId: 'gpt-5'),
        const AiRequest(systemPrompt: 's', userPrompt: 'u', thinking: ThinkingLevel.deep),
      );
      final body = jsonDecode(seen!.body) as Map<String, dynamic>;
      expect(body['reasoning_effort'], 'medium');
    });
  });

  group('Anthropic 协议差异', () {
    test('x-api-key、system 字段、base64 图片与 thinking budget', () async {
      http.Request? seen;
      final client = _client((req) async {
        return _json({
            'content': [
              {'type': 'text', 'text': '答案 A'},
            ],
            'usage': {'input_tokens': 5, 'output_tokens': 7},
          });
      }, capture: (r) => seen = r);

      final resp = await client.complete(
        _cfg(provider: ProviderKind.anthropic, modelId: 'claude-sonnet-4'),
        AiRequest(
          systemPrompt: 'sys',
          userPrompt: '题干',
          images: [AiImage(bytes: utf8.encode('img'), mimeType: 'image/jpeg')],
          thinking: ThinkingLevel.deep,
        ),
      );

      expect(seen!.url.toString(), 'https://api.anthropic.com/v1/messages');
      expect(seen!.headers['x-api-key'], 'sk-test-key');
      expect(seen!.headers['anthropic-version'], isNotEmpty);
      expect(seen!.headers['Authorization'], isNull);
      final body = jsonDecode(seen!.body) as Map<String, dynamic>;
      expect(body['system'], 'sys');
      expect(body['thinking']['type'], 'enabled');
      expect(body['thinking']['budget_tokens'], 4096);
      expect(body['max_tokens'], greaterThanOrEqualTo(4096 + 4096));
      final content = body['messages'][0]['content'] as List;
      expect(content.first['source']['media_type'], 'image/jpeg');
      expect(resp.text, '答案 A');
      expect(resp.usage.total, 12);
    });
  });

  group('Gemini 协议差异', () {
    test('URL key 参数、inline_data、thinkingConfig 与 grounding 引用', () async {
      http.Request? seen;
      final client = _client((req) async {
        return _json({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': '答案 B'}
                  ]
                },
                'groundingMetadata': {
                  'groundingChunks': [
                    {
                      'web': {'uri': 'https://edu.example/b', 'title': '参考资料'}
                    }
                  ]
                }
              }
            ],
            'usageMetadata': {'promptTokenCount': 3, 'candidatesTokenCount': 4},
          });
      }, capture: (r) => seen = r);

      final resp = await client.complete(
        _cfg(provider: ProviderKind.gemini, modelId: 'gemini-2.5-pro'),
        AiRequest(
          systemPrompt: 'sys',
          userPrompt: '题干',
          images: [AiImage(bytes: utf8.encode('img'), mimeType: 'image/png')],
          thinking: ThinkingLevel.maximum,
          webSearch: true,
        ),
      );

      expect(seen!.url.path, contains('/models/gemini-2.5-pro:generateContent'));
      expect(seen!.url.queryParameters['key'], 'sk-test-key');
      final body = jsonDecode(seen!.body) as Map<String, dynamic>;
      expect(body['system_instruction']['parts'][0]['text'], 'sys');
      final parts = body['contents'][0]['parts'] as List;
      expect(parts[0]['text'], '题干');
      expect(parts[1]['inline_data']['mime_type'], 'image/png');
      expect(body['generationConfig']['thinkingConfig']['thinkingBudget'], 24576);
      expect((body['tools'] as List).first.containsKey('google_search'), isTrue);
      expect(resp.text, '答案 B');
      expect(resp.citations.single.url, 'https://edu.example/b');
    });
  });

  group('能力边界：不支持就明确失败，不发请求', () {
    test('无视觉能力模型收到图片 → unsupported，且未发起 HTTP', () async {
      var calls = 0;
      final client = _client((req) async {
        calls++;
        return http.Response('{}', 200);
      });
      await expectLater(
        client.complete(
          _cfg(provider: ProviderKind.deepseek, modelId: 'deepseek-chat'),
          AiRequest(
            systemPrompt: 's',
            userPrompt: 'u',
            images: [AiImage(bytes: utf8.encode('x'), mimeType: 'image/png')],
          ),
        ),
        throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.unsupported)),
      );
      expect(calls, 0);
    });

    test('无原生搜索能力模型开启联网 → unsupported', () async {
      final client = _client((req) async => http.Response('{}', 200));
      await expectLater(
        client.complete(
          _cfg(provider: ProviderKind.deepseek, modelId: 'deepseek-chat'),
          const AiRequest(systemPrompt: 's', userPrompt: 'u', webSearch: true),
        ),
        throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.unsupported)),
      );
    });

    test('模型不支持深度思考 → unsupported 并提示可用等级', () async {
      final client = _client((req) async => http.Response('{}', 200));
      await expectLater(
        client.complete(
          _cfg(provider: ProviderKind.deepseek, modelId: 'deepseek-chat'),
          const AiRequest(systemPrompt: 's', userPrompt: 'u', thinking: ThinkingLevel.deep),
        ),
        throwsA(isA<AiException>()
            .having((e) => e.kind, 'kind', AiErrorKind.unsupported)
            .having((e) => e.message, 'message', contains('标准模式'))),
      );
    });
  });

  group('错误处理与重试', () {
    test('500 后重试成功（指数退避）', () async {
      var attempts = 0;
      final client = _client((req) async {
        attempts++;
        if (attempts == 1) return _json({'error': {'message': 'boom'}}, 500);
        return _json({'choices': [{'message': {'content': 'ok'}}]});
      });
      final resp = await client.complete(
        _cfg(maxRetries: 1),
        const AiRequest(systemPrompt: 's', userPrompt: 'u'),
      );
      expect(attempts, 2);
      expect(resp.text, 'ok');
    });

    test('401 不重试，映射为鉴权失败', () async {
      var attempts = 0;
      final client = _client((req) async {
        attempts++;
        return _json({'error': {'message': 'invalid key'}}, 401);
      });
      await expectLater(
        client.complete(
          _cfg(maxRetries: 3),
          const AiRequest(systemPrompt: 's', userPrompt: 'u'),
        ),
        throwsA(isA<AiException>()
            .having((e) => e.kind, 'kind', AiErrorKind.auth)
            .having((e) => e.statusCode, 'status', 401)),
      );
      expect(attempts, 1);
    });

    test('429 映射为限流并可重试', () async {
      final client = _client((req) async => _json({'error': {'message': 'slow down'}}, 429));
      await expectLater(
        client.complete(
          _cfg(maxRetries: 1),
          const AiRequest(systemPrompt: 's', userPrompt: 'u'),
        ),
        throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.rateLimit)),
      );
    });

    test('超时映射为 timeout', () async {
      final client = AiClient(
        httpClient: MockClient((req) async {
          await Future<void>.delayed(const Duration(milliseconds: 300));
          return http.Response('{}', 200);
        }),
        apiKeyResolver: (_) async => 'k',
      );
      await expectLater(
        client.complete(
          _cfg(timeoutMs: 100),
          const AiRequest(systemPrompt: 's', userPrompt: 'u'),
        ),
        throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.timeout)),
      );
    });

    test('缺少 API Key → config 错误', () async {
      final client = AiClient(
        httpClient: MockClient((req) async => http.Response('{}', 200)),
        apiKeyResolver: (_) async => '',
      );
      await expectLater(
        client.complete(_cfg(), const AiRequest(systemPrompt: 's', userPrompt: 'u')),
        throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.config)),
      );
    });

    test('连接测试返回可读结果', () async {
      final client = _client(
        (req) async => _json({
              'choices': [
                {
                  'message': {'content': '可用'}
                }
              ]
            }),
      );
      final result = await client.testConnection(_cfg());
      expect(result.ok, isTrue);
      expect(result.reply, '可用');
    });
  });

  group('JSON 提取', () {
    test('容忍 Markdown 代码围栏与前后说明', () {
      final obj = tryParseJsonObject('说明文字\n```json\n{"a":1,"b":[2]}\n```\n结束');
      expect(obj?['a'], 1);
      expect((obj?['b'] as List).first, 2);
    });

    test('无 JSON 时返回 null', () {
      expect(tryParseJsonObject('模型没有按要求输出'), isNull);
    });
  });
}
