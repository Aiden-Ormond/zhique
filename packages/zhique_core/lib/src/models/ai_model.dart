import 'enums.dart';

/// AI 服务商标识。除 customOpenAi 外均为预置模板，可自由修改 Base URL / Model ID。
enum ProviderKind {
  openai('OpenAI', 'https://api.openai.com/v1'),
  gemini('Google Gemini', 'https://generativelanguage.googleapis.com/v1beta'),
  anthropic('Anthropic Claude', 'https://api.anthropic.com/v1'),
  deepseek('DeepSeek', 'https://api.deepseek.com/v1'),
  qwen('阿里云通义千问', 'https://dashscope.aliyuncs.com/compatible-mode/v1'),
  zhipu('智谱 AI', 'https://open.bigmodel.cn/api/paas/v4'),
  customOpenAi('兼容 OpenAI 的自定义服务', '');

  const ProviderKind(this.label, this.defaultBaseUrl);
  final String label;
  final String defaultBaseUrl;

  static ProviderKind fromName(String? name) => ProviderKind.values.firstWhere(
        (e) => e.name == name,
        orElse: () => ProviderKind.customOpenAi,
      );

  bool get isOpenAiCompatible =>
      this == ProviderKind.openai ||
      this == ProviderKind.deepseek ||
      this == ProviderKind.qwen ||
      this == ProviderKind.zhipu ||
      this == ProviderKind.customOpenAi;
}

/// 模型能力声明。来自预置模板 + 用户显式覆盖，用于“不支持就明说”，绝不伪造。
class ModelCapabilities {
  const ModelCapabilities({
    required this.vision,
    required this.nativeSearch,
    required this.thinkingLevels,
    required this.jsonMode,
    this.note,
  });

  final bool vision;
  final bool nativeSearch;
  final Set<ThinkingLevel> thinkingLevels;
  final bool jsonMode;
  final String? note;

  bool get supportsThinking => thinkingLevels.length > 1;

  Map<String, dynamic> toJson() => {
        'vision': vision,
        'nativeSearch': nativeSearch,
        'thinkingLevels': thinkingLevels.map((e) => e.name).toList(),
        'jsonMode': jsonMode,
        if (note != null) 'note': note,
      };

  static ModelCapabilities fromJson(Map<String, dynamic> j) => ModelCapabilities(
        vision: j['vision'] as bool? ?? false,
        nativeSearch: j['nativeSearch'] as bool? ?? false,
        thinkingLevels: ((j['thinkingLevels'] as List?) ?? const ['standard'])
            .map((e) => ThinkingLevel.fromName(e as String?))
            .toSet(),
        jsonMode: j['jsonMode'] as bool? ?? false,
        note: j['note'] as String?,
      );
}

/// 各供应商的默认能力模板。用户可在添加模型时按实际订阅/模型覆盖。
class ProviderTemplates {
  static ModelCapabilities defaults(ProviderKind kind, String modelId) {
    final m = modelId.toLowerCase();
    switch (kind) {
      case ProviderKind.openai:
        return ModelCapabilities(
          vision: m.contains('gpt-4') || m.contains('gpt-5') || m.contains('o3') || m.contains('o4'),
          nativeSearch: m.startsWith('gpt-4o') || m.contains('gpt-5') || m.contains('search'),
          thinkingLevels: {
            ThinkingLevel.standard,
            if (m.startsWith('o') || m.contains('gpt-5')) ThinkingLevel.deep,
            if (m.contains('gpt-5') || m.contains('o3')) ThinkingLevel.maximum,
          },
          jsonMode: true,
        );
      case ProviderKind.gemini:
        return ModelCapabilities(
          vision: true,
          nativeSearch: true,
          thinkingLevels: {
            ThinkingLevel.standard,
            if (m.contains('2.5') || m.contains('3')) ThinkingLevel.deep,
            if (m.contains('2.5') || m.contains('3')) ThinkingLevel.maximum,
          },
          jsonMode: true,
        );
      case ProviderKind.anthropic:
        return ModelCapabilities(
          vision: true,
          nativeSearch: true,
          thinkingLevels: {
            ThinkingLevel.standard,
            if (m.contains('sonnet') || m.contains('opus') || m.contains('4')) ThinkingLevel.deep,
            if (m.contains('sonnet') || m.contains('opus')) ThinkingLevel.maximum,
          },
          jsonMode: false,
          note: 'Claude 无 JSON 模式，使用结构化提示词约束输出。',
        );
      case ProviderKind.deepseek:
        return ModelCapabilities(
          vision: false,
          nativeSearch: false,
          thinkingLevels: {
            ThinkingLevel.standard,
            if (m.contains('reasoner') || m.contains('v3.2')) ThinkingLevel.deep,
          },
          jsonMode: true,
          note: 'DeepSeek 文本模型不支持图片输入，视觉任务需另配视觉模型；官方 API 无联网搜索工具。',
        );
      case ProviderKind.qwen:
        return ModelCapabilities(
          vision: m.contains('vl') || m.contains('omni') || m.contains('qwen3'),
          nativeSearch: true,
          thinkingLevels: {
            ThinkingLevel.standard,
            if (m.contains('qwen3') || m.contains('qwq')) ThinkingLevel.deep,
          },
          jsonMode: true,
        );
      case ProviderKind.zhipu:
        return ModelCapabilities(
          vision: m.contains('v') || m.contains('glm-4.5v') || m.contains('glm-4v'),
          nativeSearch: true,
          thinkingLevels: {
            ThinkingLevel.standard,
            if (m.contains('glm-4.5') || m.contains('glm-5')) ThinkingLevel.deep,
          },
          jsonMode: true,
        );
      case ProviderKind.customOpenAi:
        return const ModelCapabilities(
          vision: false,
          nativeSearch: false,
          thinkingLevels: {ThinkingLevel.standard},
          jsonMode: false,
          note: '自定义服务能力未知，请在添加时按实际能力勾选。',
        );
    }
  }
}

/// 单个 AI 模型配置。API Key 不进入该类，仅保存安全存储中的引用键 [apiKeyRef]。
class AiModelConfig {
  const AiModelConfig({
    required this.id,
    required this.displayName,
    required this.provider,
    required this.baseUrl,
    required this.modelId,
    this.apiKeyRef = '',
    this.timeoutMs = 120000,
    this.maxRetries = 2,
    required this.capabilities,
    this.purposes = const {ModelPurpose.subjectiveGrading},
    this.enabled = true,
    this.isDefault = false,
    this.reasoningModelId,
    this.extraHeaders = const {},
    this.remark = '',
  });

  final String id;
  final String displayName;
  final ProviderKind provider;
  final String baseUrl;
  final String modelId;
  final String apiKeyRef;
  final int timeoutMs;
  final int maxRetries;
  final ModelCapabilities capabilities;
  final Set<ModelPurpose> purposes;
  final bool enabled;
  final bool isDefault;

  /// 部分供应商（如 DeepSeek）通过切换到推理模型实现深度思考。
  final String? reasoningModelId;
  final Map<String, String> extraHeaders;
  final String remark;

  bool supports(ThinkingLevel level) => capabilities.thinkingLevels.contains(level);
  bool get supportsSearch => capabilities.nativeSearch;
  bool get supportsVision => capabilities.vision;

  /// 实际调用的模型 ID（深度思考时可能切换到推理模型）。
  String modelIdFor(ThinkingLevel level) {
    if (level == ThinkingLevel.standard) return modelId;
    return reasoningModelId ?? modelId;
  }

  AiModelConfig copyWith({
    String? displayName,
    ProviderKind? provider,
    String? baseUrl,
    String? modelId,
    String? apiKeyRef,
    int? timeoutMs,
    int? maxRetries,
    ModelCapabilities? capabilities,
    Set<ModelPurpose>? purposes,
    bool? enabled,
    bool? isDefault,
    String? reasoningModelId,
    Map<String, String>? extraHeaders,
    String? remark,
  }) {
    return AiModelConfig(
      id: id,
      displayName: displayName ?? this.displayName,
      provider: provider ?? this.provider,
      baseUrl: baseUrl ?? this.baseUrl,
      modelId: modelId ?? this.modelId,
      apiKeyRef: apiKeyRef ?? this.apiKeyRef,
      timeoutMs: timeoutMs ?? this.timeoutMs,
      maxRetries: maxRetries ?? this.maxRetries,
      capabilities: capabilities ?? this.capabilities,
      purposes: purposes ?? this.purposes,
      enabled: enabled ?? this.enabled,
      isDefault: isDefault ?? this.isDefault,
      reasoningModelId: reasoningModelId ?? this.reasoningModelId,
      extraHeaders: extraHeaders ?? this.extraHeaders,
      remark: remark ?? this.remark,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'displayName': displayName,
        'provider': provider.name,
        'baseUrl': baseUrl,
        'modelId': modelId,
        'apiKeyRef': apiKeyRef,
        'timeoutMs': timeoutMs,
        'maxRetries': maxRetries,
        'capabilities': capabilities.toJson(),
        'purposes': purposes.map((e) => e.name).toList(),
        'enabled': enabled,
        'isDefault': isDefault,
        if (reasoningModelId != null) 'reasoningModelId': reasoningModelId,
        'extraHeaders': extraHeaders,
        'remark': remark,
      };

  static AiModelConfig fromJson(Map<String, dynamic> j) => AiModelConfig(
        id: j['id'] as String,
        displayName: (j['displayName'] as String?) ?? '未命名模型',
        provider: ProviderKind.fromName(j['provider'] as String?),
        baseUrl: (j['baseUrl'] as String?) ?? '',
        modelId: (j['modelId'] as String?) ?? '',
        apiKeyRef: (j['apiKeyRef'] as String?) ?? '',
        timeoutMs: (j['timeoutMs'] as num?)?.toInt() ?? 120000,
        maxRetries: (j['maxRetries'] as num?)?.toInt() ?? 2,
        capabilities: ModelCapabilities.fromJson(
          (j['capabilities'] as Map?)?.cast<String, dynamic>() ?? const {},
        ),
        purposes: ((j['purposes'] as List?) ?? const [])
            .map((e) => ModelPurpose.fromName(e as String?))
            .toSet(),
        enabled: j['enabled'] as bool? ?? true,
        isDefault: j['isDefault'] as bool? ?? false,
        reasoningModelId: j['reasoningModelId'] as String?,
        extraHeaders: ((j['extraHeaders'] as Map?) ?? const {})
            .map((k, v) => MapEntry(k.toString(), v.toString())),
        remark: (j['remark'] as String?) ?? '',
      );
}
