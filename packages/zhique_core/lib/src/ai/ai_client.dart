import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/ai_model.dart';
import '../models/enums.dart';

/// AI 调用错误分类。用于决定是否重试、是否需要人工介入。
enum AiErrorKind {
  config('配置不完整'),
  network('网络连接失败'),
  timeout('请求超时'),
  auth('鉴权失败'),
  quota('额度不足'),
  rateLimit('触发限流'),
  badRequest('请求被拒绝'),
  server('服务端错误'),
  badResponse('返回格式异常'),
  unsupported('模型不支持该能力'),
  cancelled('已取消');

  const AiErrorKind(this.label);
  final String label;

  bool get retryable =>
      this == AiErrorKind.network ||
      this == AiErrorKind.timeout ||
      this == AiErrorKind.rateLimit ||
      this == AiErrorKind.server;
}

class AiException implements Exception {
  AiException(this.kind, this.message, {this.statusCode, this.provider, this.cause});
  final AiErrorKind kind;
  final String message;
  final int? statusCode;
  final ProviderKind? provider;
  final Object? cause;

  @override
  String toString() => 'AiException(${kind.name}, ${statusCode ?? '-'}): $message';
}

class AiCitation {
  const AiCitation({required this.title, required this.url});
  final String title;
  final String url;

  @override
  String toString() => '$title <$url>';
}

class AiMessage {
  const AiMessage(this.role, this.text);
  final String role;
  final String text;
}

class AiImage {
  const AiImage({required this.bytes, required this.mimeType});
  final Uint8List bytes;
  final String mimeType;
}

/// 一次模型调用请求。所有高级开关都在这里显式声明，便于审计。
class AiRequest {
  const AiRequest({
    required this.systemPrompt,
    required this.userPrompt,
    this.purpose = '通用',
    this.images = const [],
    this.jsonMode = false,
    this.thinking = ThinkingLevel.standard,
    this.webSearch = false,
    this.temperature = 0.1,
    this.maxTokens = 4096,
  });

  final String systemPrompt;
  final String userPrompt;
  final String purpose;
  final List<AiImage> images;
  final bool jsonMode;
  final ThinkingLevel thinking;
  final bool webSearch;
  final double temperature;
  final int maxTokens;
}

class AiUsage {
  const AiUsage({this.promptTokens = 0, this.completionTokens = 0});
  final int promptTokens;
  final int completionTokens;
  int get total => promptTokens + completionTokens;

  Map<String, dynamic> toJson() => {
        'prompt': promptTokens,
        'completion': completionTokens,
      };
}

class AiResponse {
  const AiResponse({
    required this.text,
    this.citations = const [],
    this.modelId = '',
    this.usage = const AiUsage(),
    this.latencyMs = 0,
    this.searchUsed = false,
    this.thinkingApplied = ThinkingLevel.standard,
  });

  final String text;
  final List<AiCitation> citations;
  final String modelId;
  final AiUsage usage;
  final int latencyMs;
  final bool searchUsed;
  final ThinkingLevel thinkingApplied;

  AiResponse copyWith({List<AiCitation>? citations}) => AiResponse(
        text: text,
        citations: citations ?? this.citations,
        modelId: modelId,
        usage: usage,
        latencyMs: latencyMs,
        searchUsed: searchUsed,
        thinkingApplied: thinkingApplied,
      );
}

class ConnectionTestResult {
  const ConnectionTestResult({
    required this.ok,
    required this.message,
    this.latencyMs = 0,
    this.reply = '',
    this.kind,
  });
  final bool ok;
  final String message;
  final int latencyMs;
  final String reply;
  final AiErrorKind? kind;
}

/// 供应商适配 + 重试 + 超时 + 结构化解析。
///
/// 真实差异在此处理：认证头、请求体结构、思考参数、联网搜索工具、图片编码、引用解析。
class AiClient {
  AiClient({
    http.Client? httpClient,
    Future<String> Function(String ref)? apiKeyResolver,
    void Function(String message, {Object? error})? logger,
    Random? random,
  })  : _http = httpClient ?? http.Client(),
        _resolveKey = apiKeyResolver ?? ((ref) async => ''),
        _log = logger,
        _random = random ?? Random();

  final http.Client _http;
  final Future<String> Function(String ref) _resolveKey;
  final void Function(String message, {Object? error})? _log;
  final Random _random;

  static const String _anthropicVersion = '2023-06-01';

  /// 发起一次带重试的模型调用。
  Future<AiResponse> complete(AiModelConfig model, AiRequest request) async {
    if (model.baseUrl.trim().isEmpty) {
      throw AiException(AiErrorKind.config, '未配置 API Base URL', provider: model.provider);
    }
    if (model.modelId.trim().isEmpty) {
      throw AiException(AiErrorKind.config, '未配置 Model ID', provider: model.provider);
    }
    if (request.webSearch && !model.capabilities.nativeSearch) {
      throw AiException(
        AiErrorKind.unsupported,
        '${model.displayName}（${model.provider.label}）不支持联网搜索，已阻止本次请求。'
        '请关闭联网搜索，或在“AI 模型”中更换支持原生搜索的模型。',
        provider: model.provider,
      );
    }
    if (request.thinking != ThinkingLevel.standard && !model.supports(request.thinking)) {
      throw AiException(
        AiErrorKind.unsupported,
        '${model.displayName} 不支持“${request.thinking.label}”，可用等级：'
        '${model.capabilities.thinkingLevels.map((e) => e.label).join('、')}',
        provider: model.provider,
      );
    }
    if (request.images.isNotEmpty && !model.capabilities.vision) {
      throw AiException(
        AiErrorKind.unsupported,
        '${model.displayName} 未声明图片输入能力，无法进行 OCR 与图片理解。'
        '请为该任务指定支持视觉的模型。',
        provider: model.provider,
      );
    }

    final key = await _resolveKey(model.apiKeyRef);
    // 部分本地推理服务无需 Key；除 gemini/gemini 风格外，Base URL 已填即可。
    if (key.trim().isEmpty && model.provider != ProviderKind.customOpenAi) {
      throw AiException(AiErrorKind.config, '未找到可用的 API Key，请在设置中重新保存模型配置',
          provider: model.provider);
    }

    final attempts = model.maxRetries + 1;
    AiException? last;
    for (var attempt = 0; attempt < attempts; attempt++) {
      final sw = Stopwatch()..start();
      try {
        final payload = _buildPayload(model, request, key);
        final response = await _http
            .post(
              Uri.parse(payload.url),
              headers: payload.headers,
              body: jsonEncode(payload.body),
            )
            .timeout(Duration(milliseconds: model.timeoutMs));
        sw.stop();
        final decoded = _decodeBody(response);
        if (response.statusCode >= 400) {
          throw _mapHttpError(model, response.statusCode, decoded);
        }
        final parsed = _parseResponse(model, request, decoded);
        return AiResponse(
          text: parsed.text,
          citations: parsed.citations,
          modelId: model.modelIdFor(request.thinking),
          usage: parsed.usage,
          latencyMs: sw.elapsedMilliseconds,
          searchUsed: request.webSearch,
          thinkingApplied: request.thinking,
        );
      } on AiException catch (e) {
        last = e;
        if (!e.kind.retryable || attempt == attempts - 1) rethrow;
        _log?.call('AI 调用失败，准备重试（第 ${attempt + 1} 次）：${e.message}', error: e);
      } on TimeoutException catch (e) {
        last = AiException(AiErrorKind.timeout,
            '模型响应超过 ${model.timeoutMs ~/ 1000} 秒未返回', provider: model.provider, cause: e);
        if (attempt == attempts - 1) throw last;
        _log?.call('模型响应超时，准备重试（第 ${attempt + 1} 次）');
      } on http.ClientException catch (e) {
        last = AiException(AiErrorKind.network, '网络请求失败：${e.message}',
            provider: model.provider, cause: e);
        if (attempt == attempts - 1) throw last;
        _log?.call('网络异常，准备重试（第 ${attempt + 1} 次）：${e.message}');
      } catch (e) {
        throw AiException(AiErrorKind.badResponse, '模型返回无法解析：$e',
            provider: model.provider, cause: e);
      }
      // 指数退避 + 抖动，避免同时打爆限流。
      final backoff = 600 * pow(2, attempt).toInt() + _random.nextInt(400);
      await Future<void>.delayed(Duration(milliseconds: backoff));
    }
    throw last ?? AiException(AiErrorKind.server, '未知调用失败', provider: model.provider);
  }

  /// 要求模型返回 JSON 对象；解析失败抛出 badResponse 便于上层降级或重试。
  Future<Map<String, dynamic>> completeJson(AiModelConfig model, AiRequest request) async {
    final resp = await complete(model, request);
    final obj = tryParseJsonObject(resp.text);
    if (obj == null) {
      throw AiException(AiErrorKind.badResponse, '模型未返回合法 JSON', provider: model.provider);
    }
    return obj;
  }

  /// 连接测试：使用最小请求验证 Key、Base URL 与 Model ID 三者是否可用。
  Future<ConnectionTestResult> testConnection(AiModelConfig model) async {
    final sw = Stopwatch()..start();
    try {
      final resp = await complete(
        model,
        const AiRequest(
          systemPrompt: '你是连通性检查助手。',
          userPrompt: '请只回复两个字：可用',
          maxTokens: 64,
          temperature: 0,
          purpose: '连接测试',
        ),
      );
      sw.stop();
      return ConnectionTestResult(
        ok: true,
        message: '连接成功，模型已返回内容',
        latencyMs: sw.elapsedMilliseconds,
        reply: resp.text.trim(),
      );
    } on AiException catch (e) {
      return ConnectionTestResult(
        ok: false,
        message: e.message,
        latencyMs: sw.elapsedMilliseconds,
        kind: e.kind,
      );
    }
  }

  // ---------------------------------------------------------------- 请求构建

  _Payload _buildPayload(AiModelConfig model, AiRequest req, String key) {
    switch (model.provider) {
      case ProviderKind.anthropic:
        return _anthropicPayload(model, req, key);
      case ProviderKind.gemini:
        return _geminiPayload(model, req, key);
      default:
        return _openAiPayload(model, req, key);
    }
  }

  String _join(String base, String path) {
    final b = base.trim().replaceAll(RegExp(r'/+$'), '');
    if (b.endsWith(path)) return b;
    return '$b$path';
  }

  Map<String, String> _openAiHeaders(AiModelConfig model, String key) => {
        'Content-Type': 'application/json',
        if (key.trim().isNotEmpty) 'Authorization': 'Bearer ${key.trim()}',
        ...model.extraHeaders,
      };

  _Payload _openAiPayload(AiModelConfig model, AiRequest req, String key) {
    if (req.images.isNotEmpty) {
      final check = _visionGuard(model);
      if (check != null) throw check;
    }
    if (req.webSearch && !model.capabilities.nativeSearch) {
      throw AiException(AiErrorKind.unsupported, '该模型未开启联网搜索能力', provider: model.provider);
    }
    final userContent = <Map<String, dynamic>>[
      {'type': 'text', 'text': req.userPrompt},
      for (final img in req.images)
        {
          'type': 'image_url',
          'image_url': {'url': 'data:${img.mimeType};base64,${base64Encode(img.bytes)}'},
        },
    ];

    final body = <String, dynamic>{
      'model': model.modelIdFor(req.thinking),
      'messages': [
        {'role': 'system', 'content': req.systemPrompt},
        {'role': 'user', 'content': req.images.isEmpty ? req.userPrompt : userContent},
      ],
      'temperature': req.temperature,
      if (model.provider == ProviderKind.openai)
        'max_completion_tokens': req.maxTokens
      else
        'max_tokens': req.maxTokens,
      if (req.jsonMode && model.capabilities.jsonMode) 'response_format': {'type': 'json_object'},
      ..._thinkingParams(model, req),
      ..._searchParams(model, req),
    };

    return _Payload(
      url: _join(model.baseUrl, '/chat/completions'),
      headers: _openAiHeaders(model, key),
      body: body,
    );
  }

  Map<String, dynamic> _thinkingParams(AiModelConfig model, AiRequest req) {
    if (req.thinking == ThinkingLevel.standard) return const {};
    switch (model.provider) {
      case ProviderKind.openai:
        return {
          'reasoning_effort': req.thinking == ThinkingLevel.maximum ? 'high' : 'medium',
        };
      case ProviderKind.qwen:
        return {
          'enable_thinking': true,
          'thinking_budget': req.thinking == ThinkingLevel.maximum ? 32768 : 8192,
        };
      case ProviderKind.zhipu:
        return {
          'thinking': {'type': 'enabled'},
        };
      case ProviderKind.deepseek:
        // 由 modelIdFor 切换到推理模型；DeepSeek 无独立思考强度参数。
        return {
          'reasoning': {'enabled': true},
        };
      case ProviderKind.anthropic:
        return {
          'thinking': {
            'type': 'enabled',
            'budget_tokens': _anthropicBudget(req.thinking),
          },
        };
      case ProviderKind.gemini:
      case ProviderKind.customOpenAi:
        return const {};
    }
  }

  Map<String, dynamic> _searchParams(AiModelConfig model, AiRequest req) {
    if (!req.webSearch) return const {};
    switch (model.provider) {
      case ProviderKind.openai:
        return {
          'tools': [
            {'type': 'web_search_preview'},
          ],
        };
      case ProviderKind.qwen:
        return {
          'enable_search': true,
          'search_options': {'forced_search': true},
        };
      case ProviderKind.zhipu:
        return {
          'tools': [
            {
              'type': 'web_search',
              'web_search': {'enable': true, 'search_result': true},
            }
          ],
        };
      case ProviderKind.anthropic:
        return {
          'tools': [
            {
              'type': 'web_search_20250305',
              'name': 'web_search',
              'max_uses': 5,
            }
          ],
        };
      case ProviderKind.deepseek:
      case ProviderKind.gemini:
      case ProviderKind.customOpenAi:
        throw AiException(AiErrorKind.unsupported, '该供应商无原生联网搜索工具', provider: model.provider);
    }
  }

  AiException? _visionGuard(AiModelConfig model) {
    if (model.capabilities.vision) return null;
    return AiException(
      AiErrorKind.unsupported,
      '${model.displayName} 未启用图片输入，无法读取答题卡图像',
      provider: model.provider,
    );
  }

  int _anthropicBudget(ThinkingLevel level) {
    switch (level) {
      case ThinkingLevel.standard:
        return 0;
      case ThinkingLevel.deep:
        return 4096;
      case ThinkingLevel.maximum:
        return 16384;
    }
  }

  _Payload _anthropicPayload(AiModelConfig model, AiRequest req, String key) {
    final budget = _anthropicBudget(req.thinking);
    final maxTokens = budget == 0 ? req.maxTokens : max(budget + 4096, req.maxTokens);

    final content = <Map<String, dynamic>>[
      for (final img in req.images)
        {
          'type': 'image',
          'source': {
            'type': 'base64',
            'media_type': img.mimeType,
            'data': base64Encode(img.bytes),
          },
        },
      {'type': 'text', 'text': req.userPrompt},
    ];

    final body = <String, dynamic>{
      'model': model.modelIdFor(req.thinking),
      'max_tokens': maxTokens,
      'system': req.systemPrompt,
      'messages': [
        {'role': 'user', 'content': req.images.isEmpty ? req.userPrompt : content},
      ],
      if (budget > 0)
        'thinking': {'type': 'enabled', 'budget_tokens': budget},
      if (req.webSearch)
        'tools': [
          {'type': 'web_search_20250305', 'name': 'web_search', 'max_uses': 5}
        ],
      'temperature': req.thinking == ThinkingLevel.standard ? req.temperature : 1.0,
      'metadata': {'user_id': 'zhique'},
    };

    return _Payload(
      url: _join(model.baseUrl, '/messages'),
      headers: {
        'Content-Type': 'application/json',
        'x-api-key': key.trim(),
        'anthropic-version': _anthropicVersion,
        ...model.extraHeaders,
      },
      body: body,
    );
  }

  _Payload _geminiPayload(AiModelConfig model, AiRequest req, String key) {
    final parts = <Map<String, dynamic>>[
      {'text': req.userPrompt},
      for (final img in req.images)
        {
          'inline_data': {
            'mime_type': img.mimeType,
            'data': base64Encode(img.bytes),
          }
        },
    ];

    final thinkingBudget = switch (req.thinking) {
      ThinkingLevel.standard => 0,
      ThinkingLevel.deep => 8192,
      ThinkingLevel.maximum => 24576,
    };

    final body = <String, dynamic>{
      'system_instruction': {
        'parts': [
          {'text': req.systemPrompt}
        ]
      },
      'contents': [
        {'role': 'user', 'parts': parts}
      ],
      'generationConfig': <String, dynamic>{
        'temperature': req.temperature,
        'maxOutputTokens': req.maxTokens,
        if (req.jsonMode) 'responseMimeType': 'application/json',
        if (model.supports(req.thinking)) 'thinkingConfig': {'thinkingBudget': thinkingBudget},
      },
      if (req.webSearch)
        'tools': [
          {'google_search': <String, dynamic>{}}
        ],
    };

    final version = model.modelIdFor(req.thinking);
    return _Payload(
      url: '${_join(model.baseUrl, '')}/models/$version:generateContent?key=${Uri.encodeQueryComponent(key.trim())}',
      headers: {'Content-Type': 'application/json', ...model.extraHeaders},
      body: body,
    );
  }

  // ---------------------------------------------------------------- 响应解析

  Map<String, dynamic> _decodeBody(http.Response response) {
    final raw = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (raw.trim().isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      return {'raw': decoded};
    } catch (_) {
      return {'raw': raw};
    }
  }

  AiException _mapHttpError(AiModelConfig model, int status, Map<String, dynamic> body) {
    final detail = _errorDetail(body);
    AiErrorKind kind;
    if (status == 401 || status == 403) {
      kind = AiErrorKind.auth;
    } else if (status == 402 || status == 429 && detail.contains('quota')) {
      kind = AiErrorKind.quota;
    } else if (status == 429) {
      kind = AiErrorKind.rateLimit;
    } else if (status >= 500) {
      kind = AiErrorKind.server;
    } else if (status == 404) {
      kind = AiErrorKind.config;
    } else {
      kind = AiErrorKind.badRequest;
    }
    return AiException(kind, '$status ${kind.label}：$detail',
        statusCode: status, provider: model.provider);
  }

  String _errorDetail(Map<String, dynamic> body) {
    final err = body['error'];
    if (err is Map) {
      final msg = err['message'] ?? err['msg'] ?? err['code'];
      if (msg != null) return '$msg';
      return jsonEncode(err);
    }
    if (err is String) return err;
    if (body['message'] != null) return '${body['message']}';
    if (body['raw'] != null) return '${body['raw']}'.substring(0, min(200, '${body['raw']}'.length));
    return '服务端未提供错误详情';
  }

  _ParsedResponse _parseResponse(AiModelConfig model, AiRequest req, Map<String, dynamic> body) {
    switch (model.provider) {
      case ProviderKind.anthropic:
        return _parseAnthropic(body);
      case ProviderKind.gemini:
        return _parseGemini(body);
      default:
        return _parseOpenAi(body);
    }
  }

  _ParsedResponse _parseOpenAi(Map<String, dynamic> body) {
    final choices = body['choices'];
    var text = '';
    final citations = <AiCitation>[];
    AiUsage usage = const AiUsage();

    if (choices is List && choices.isNotEmpty) {
      final msg = (choices.first as Map)['message'];
      if (msg is Map) {
        final content = msg['content'];
        text = _flattenContent(content);
        final annotations = msg['annotations'];
        if (annotations is List) {
          for (final a in annotations) {
            if (a is Map && a['url_citation'] is Map) {
              final c = a['url_citation'] as Map;
              citations.add(AiCitation(
                title: '${c['title'] ?? c['url'] ?? '来源'}',
                url: '${c['url'] ?? ''}',
              ));
            }
          }
        }
      }
    }
    // 兼容 DashScope / 智谱 的搜索来源结构
    final searchInfo = body['search_info'];
    if (searchInfo is Map && searchInfo['search_results'] is List) {
      for (final r in searchInfo['search_results'] as List) {
        if (r is Map) {
          citations.add(AiCitation(
            title: '${r['title'] ?? r['site_name'] ?? '来源'}',
            url: '${r['url'] ?? r['link'] ?? ''}',
          ));
        }
      }
    }
    final u = body['usage'];
    if (u is Map) {
      usage = AiUsage(
        promptTokens: (u['prompt_tokens'] as num?)?.toInt() ?? 0,
        completionTokens: (u['completion_tokens'] as num?)?.toInt() ?? 0,
      );
    }
    return _ParsedResponse(text: text, citations: _dedupe(citations), usage: usage);
  }

  String _flattenContent(dynamic content) {
    if (content == null) return '';
    if (content is String) return content;
    if (content is List) {
      final buf = StringBuffer();
      for (final part in content) {
        if (part is String) {
          buf.write(part);
        } else if (part is Map) {
          buf.write('${part['text'] ?? part['content'] ?? ''}');
        }
      }
      return buf.toString();
    }
    if (content is Map) return '${content['text'] ?? ''}';
    return '$content';
  }

  _ParsedResponse _parseAnthropic(Map<String, dynamic> body) {
    final blocks = body['content'];
    final buf = StringBuffer();
    final citations = <AiCitation>[];
    if (blocks is List) {
      for (final b in blocks) {
        if (b is! Map) continue;
        if (b['type'] == 'text') {
          buf.write('${b['text'] ?? ''}');
          final cs = b['citations'];
          if (cs is List) {
            for (final c in cs) {
              if (c is Map) {
                citations.add(AiCitation(
                  title: '${c['title'] ?? c['source'] ?? '来源'}',
                  url: '${c['url'] ?? ''}',
                ));
              }
            }
          }
        }
        if (b['type'] == 'web_search_tool_result') {
          final inner = b['content'];
          if (inner is List) {
            for (final r in inner) {
              if (r is Map && r['type'] == 'web_search_result') {
                citations.add(AiCitation(
                  title: '${r['title'] ?? '来源'}',
                  url: '${r['url'] ?? ''}',
                ));
              }
            }
          }
        }
      }
    }
    final u = body['usage'];
    final usage = u is Map
        ? AiUsage(
            promptTokens: (u['input_tokens'] as num?)?.toInt() ?? 0,
            completionTokens: (u['output_tokens'] as num?)?.toInt() ?? 0,
          )
        : const AiUsage();
    return _ParsedResponse(text: buf.toString(), citations: _dedupe(citations), usage: usage);
  }

  _ParsedResponse _parseGemini(Map<String, dynamic> body) {
    final candidates = body['candidates'];
    final buf = StringBuffer();
    final citations = <AiCitation>[];
    if (candidates is List && candidates.isNotEmpty) {
      final c = candidates.first;
      if (c is Map) {
        final content = c['content'];
        if (content is Map && content['parts'] is List) {
          for (final p in content['parts'] as List) {
            if (p is Map && p['text'] != null) buf.write('${p['text']}');
          }
        }
        final gm = c['groundingMetadata'];
        if (gm is Map && gm['groundingChunks'] is List) {
          for (final ch in gm['groundingChunks'] as List) {
            if (ch is Map && ch['web'] is Map) {
              final w = ch['web'] as Map;
              citations.add(AiCitation(
                title: '${w['title'] ?? w['uri'] ?? '来源'}',
                url: '${w['uri'] ?? ''}',
              ));
            }
          }
        }
      }
    }
    if (buf.isEmpty && body['promptFeedback'] is Map) {
      final fb = body['promptFeedback'] as Map;
      if (fb['blockReason'] != null) {
        throw AiException(AiErrorKind.badRequest, '请求被安全策略拦截：${fb['blockReason']}');
      }
    }
    final u = body['usageMetadata'];
    final usage = u is Map
        ? AiUsage(
            promptTokens: (u['promptTokenCount'] as num?)?.toInt() ?? 0,
            completionTokens: (u['candidatesTokenCount'] as num?)?.toInt() ?? 0,
          )
        : const AiUsage();
    return _ParsedResponse(text: buf.toString(), citations: _dedupe(citations), usage: usage);
  }

  List<AiCitation> _dedupe(List<AiCitation> items) {
    final seen = <String>{};
    final out = <AiCitation>[];
    for (final c in items) {
      if (c.url.isEmpty) continue;
      if (seen.add(c.url)) out.add(c);
    }
    return out;
  }
}

class _Payload {
  _Payload({required this.url, required this.headers, required this.body});
  final String url;
  final Map<String, String> headers;
  final Map<String, dynamic> body;
}

class _ParsedResponse {
  _ParsedResponse({required this.text, required this.citations, required this.usage});
  final String text;
  final List<AiCitation> citations;
  final AiUsage usage;
}

/// 尽力从模型输出中解析 JSON 对象（容忍 ```json 围栏与前后解释文字）。
Map<String, dynamic>? tryParseJsonObject(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final candidates = <String>[];
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false);
  for (final m in fence.allMatches(text)) {
    candidates.add(m.group(1)!.trim());
  }
  candidates.add(text);
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start >= 0 && end > start) candidates.add(text.substring(start, end + 1));

  for (final c in candidates) {
    if (c.isEmpty) continue;
    try {
      final decoded = jsonDecode(c);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } catch (_) {
      // 尝试下一个候选
    }
  }
  return null;
}
