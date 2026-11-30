import 'package:flutter/material.dart';
import 'package:zhique_core/zhique_core.dart';

import '../main.dart';
import '../state/app_state.dart';
import 'tasks.dart';
import 'theme.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key, required this.onNavigate, this.showWindowsNav = false});

  final ValueChanged<int> onNavigate;
  final bool showWindowsNav;

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = showWindowsNav || width >= 900;
    final now = DateTime.now();
    final active = state.tasks.where((t) => t.status.isRunning).toList();
    final review = state.tasks.where((t) => t.progress.reviewPending > 0).toList();

    return ListView(
      padding: EdgeInsets.all(isDesktop ? 24 : 16),
      children: [
        // 顶部品牌区
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Image.asset('assets/images/logo.png', width: isDesktop ? 52 : 40, height: isDesktop ? 52 : 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('欢迎使用智阅',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  Text(
                    '${now.year}年${now.month}月${now.day}日 · 智能 AI 阅卷，让批阅更轻松',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                  ),
                ],
              ),
            ),
            if (!isDesktop)
              IconButton(
                tooltip: '设置',
                onPressed: () => onNavigate(3),
                icon: const Icon(Icons.settings_outlined),
              ),
          ],
        ),
        const SizedBox(height: 20),

        // 主要操作
        _QuickActions(onNavigate: onNavigate, isDesktop: isDesktop),
        const SizedBox(height: 16),

        // 概况
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _MetricCard(label: '阅卷任务', value: '${state.tasks.length}', icon: Icons.assignment_outlined),
            _MetricCard(label: '进行中', value: '${active.length}', icon: Icons.play_circle_outline),
            _MetricCard(
              label: '待复核题目',
              value: '${state.tasks.fold<int>(0, (s, t) => s + t.progress.reviewPending)}',
              icon: Icons.fact_check_outlined,
            ),
            _MetricCard(label: '已配置模型', value: '${state.models.length}', icon: Icons.smart_toy_outlined),
          ],
        ),
        const SizedBox(height: 16),

        // 最近任务
        SectionCard(
          title: '最近阅卷任务',
          action: TextButton(onPressed: () => onNavigate(2), child: const Text('全部任务')),
          child: state.tasks.isEmpty
              ? EmptyHint(
                  icon: Icons.assignment_outlined,
                  text: '还没有阅卷任务，先创建第一个任务',
                  action: FilledButton.icon(
                    onPressed: () => onNavigate(1),
                    icon: const Icon(Icons.add),
                    label: const Text('新建阅卷'),
                  ),
                )
              : Column(
                  children: [
                    for (final task in state.tasks.take(5)) ...[
                      _TaskTile(task: task, onTap: () => _openTask(context, task)),
                      if (task != state.tasks.take(5).last) const Divider(height: 1),
                    ],
                  ],
                ),
        ),
        const SizedBox(height: 16),

        if (isDesktop)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SectionCard(
                  title: '待复核试卷',
                  child: review.isEmpty
                      ? const EmptyHint(icon: Icons.check_circle_outline, text: '当前没有待复核内容')
                      : Column(
                          children: [
                            for (final t in review.take(4))
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.fact_check_outlined),
                                title: Text(t.name),
                                subtitle: Text('${t.progress.reviewPending} 题待复核'),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => _openTask(context, t),
                              ),
                          ],
                        ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: SectionCard(
                  title: '最近使用模型',
                  child: state.models.isEmpty
                      ? EmptyHint(
                          icon: Icons.smart_toy_outlined,
                          text: '尚未配置 AI 模型',
                          action: TextButton(
                            onPressed: () => onNavigate(6),
                            child: const Text('去添加'),
                          ),
                        )
                      : Column(
                          children: [
                            for (final m in state.models.take(4))
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: CircleAvatar(
                                  radius: 16,
                                  backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                                  child: Text(
                                    m.displayName.substring(0, 1),
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                                    ),
                                  ),
                                ),
                                title: Text(m.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  '${m.provider.label} · ${m.capabilities.vision ? '支持图片' : '纯文本'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: m.isDefault
                                    ? const Chip(label: Text('默认'), visualDensity: VisualDensity.compact)
                                    : null,
                              ),
                          ],
                        ),
                ),
              ),
            ],
          )
        else
          SectionCard(
            title: '快捷操作',
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.upload_file_outlined),
                  title: const Text('导入试卷与答题卡'),
                  onTap: () => onNavigate(1),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.smart_toy_outlined),
                  title: const Text('配置 AI 模型'),
                  onTap: () => onNavigate(3),
                ),
              ],
            ),
          ),
      ],
    );
  }

  void _openTask(BuildContext context, GradingTask task) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => TaskDetailPage(taskId: task.id)),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({required this.onNavigate, required this.isDesktop});
  final ValueChanged<int> onNavigate;
  final bool isDesktop;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = <({String label, IconData icon, int index, bool primary})>[
      (label: '新建阅卷', icon: Icons.add_circle_outline, index: 1, primary: true),
      (label: '继续批阅', icon: Icons.play_arrow_outlined, index: 2, primary: false),
      (label: '我的任务', icon: Icons.assignment_outlined, index: 2, primary: false),
      (label: '成绩统计', icon: Icons.bar_chart_outlined, index: 5, primary: false),
    ];
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final item in items)
          SizedBox(
            width: isDesktop ? 180 : (MediaQuery.sizeOf(context).width - 44) / 2,
            height: 84,
            child: Material(
              color: item.primary ? scheme.primary : Theme.of(context).cardColor,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => onNavigate(item.index),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Icon(item.icon, color: item.primary ? scheme.onPrimary : scheme.primary),
                      Text(
                        item.label,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: item.primary ? scheme.onPrimary : scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.label, required this.value, required this.icon});
  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 150,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(icon, color: scheme.primary, size: 22),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(value, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.outline)),
            ],
          ),
        ],
      ),
    );
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({required this.task, required this.onTap});
  final GradingTask task;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(task.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(
                    '创建于 ${task.createdAt.month}月${task.createdAt.day}日 · '
                    '${task.progress.totalStudents} 份答题卡 · ${task.progress.totalQuestions} 题',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: task.progress.percent.clamp(0.0, 1.0).toDouble(),
                      minHeight: 5,
                      backgroundColor: theme.colorScheme.surfaceContainerHighest,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: statusColor(theme, task.status.label).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    task.status.label,
                    style: TextStyle(fontSize: 12, color: statusColor(theme, task.status.label)),
                  ),
                ),
                const SizedBox(height: 6),
                Text('${task.progress.percentInt}%',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
                if (task.progress.reviewPending > 0)
                  Text('待复核 ${task.progress.reviewPending}',
                      style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFFB26B00))),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
