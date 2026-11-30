import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:zhique_core/zhique_core.dart';

import 'state/app_state.dart';
import 'ui/dashboard.dart';
import 'ui/models.dart';
import 'ui/setup.dart';
import 'ui/tasks.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState();
  try {
    await state.init();
  } catch (e) {
    runApp(_BootErrorApp(message: '$e'));
    return;
  }
  runApp(ZhiqueApp(state: state));
}

/// 全局状态作用域：ChangeNotifier + InheritedNotifier（免第三方状态库）。
class ZhiqueScope extends InheritedNotifier<AppState> {
  const ZhiqueScope({super.key, required AppState state, required super.child})
      : super(notifier: state);

  static AppState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ZhiqueScope>();
    assert(scope != null, 'ZhiqueScope 未挂载');
    return scope!.notifier!;
  }
}

class ZhiqueApp extends StatelessWidget {
  const ZhiqueApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ZhiqueScope(
      state: state,
      child: AnimatedBuilder(
        animation: state,
        builder: (context, _) {
          return MaterialApp(
            title: '智阅',
            debugShowCheckedModeBanner: false,
            theme: buildZhiqueTheme(Brightness.light),
            darkTheme: buildZhiqueTheme(Brightness.dark),
            themeMode: switch (state.settings.themeMode) {
              'light' => ThemeMode.light,
              'dark' => ThemeMode.dark,
              _ => ThemeMode.system,
            },
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const RootShell(),
          );
        },
      ),
    );
  }
}

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int _index = 0;

  // Windows：工作台 / 新建阅卷 / 阅卷任务 / 试卷管理 / 学生管理 / 成绩统计 / AI 模型 / 设置
  static const _windowsDestinations = <_Dest>[
    _Dest('工作台', Icons.dashboard_outlined, Icons.dashboard),
    _Dest('新建阅卷', Icons.add_circle_outline, Icons.add_circle),
    _Dest('阅卷任务', Icons.assignment_outlined, Icons.assignment),
    _Dest('试卷管理', Icons.description_outlined, Icons.description),
    _Dest('学生管理', Icons.people_outline, Icons.people),
    _Dest('成绩统计', Icons.bar_chart_outlined, Icons.bar_chart),
    _Dest('AI 模型', Icons.smart_toy_outlined, Icons.smart_toy),
    _Dest('设置', Icons.settings_outlined, Icons.settings),
  ];

  // Android：首页 / 任务 / 统计 / 我的
  static const _androidDestinations = <_Dest>[
    _Dest('首页', Icons.home_outlined, Icons.home),
    _Dest('任务', Icons.assignment_outlined, Icons.assignment),
    _Dest('统计', Icons.insights_outlined, Icons.insights),
    _Dest('我的', Icons.person_outline, Icons.person),
  ];

  Widget _windowsPage(int index) {
    switch (index) {
      case 0:
        return DashboardPage(onNavigate: (i) => setState(() => _index = i), showWindowsNav: true);
      case 1:
        return const NewTaskPage();
      case 2:
        return const TasksPage();
      case 3:
        return const PapersPage();
      case 4:
        return const StudentsPage();
      case 5:
        return const StatisticsPage();
      case 6:
        return const ModelsPage();
      default:
        return const SettingsPage();
    }
  }

  Widget _androidPage(int index) {
    switch (index) {
      case 1:
        return const TasksPage();
      case 2:
        return const StatisticsPage();
      case 3:
        return const SettingsPage();
      default:
        return DashboardPage(onNavigate: (i) => setState(() => _index = i));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = Theme.of(context).platform == TargetPlatform.windows ||
        Theme.of(context).platform == TargetPlatform.linux ||
        Theme.of(context).platform == TargetPlatform.macOS ||
        width >= 900;

    if (!state.ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (isDesktop) {
      final wide = width >= 1200;
      return Scaffold(
        body: Row(
          children: [
            _WindowsNav(
              destinations: _windowsDestinations,
              index: _index.clamp(0, _windowsDestinations.length - 1),
              extended: wide,
              onSelect: (i) => setState(() => _index = i),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                children: [
                  _WindowsToolbar(title: _windowsDestinations[_index.clamp(0, 7)].label),
                  Expanded(child: _windowsPage(_index)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final tablet = width >= 700;
    if (tablet) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index.clamp(0, 3),
              onDestinationSelected: (i) => setState(() => _index = i),
              labelType: NavigationRailLabelType.all,
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Image.asset('assets/images/logo.png', width: 40, height: 40),
              ),
              destinations: [
                for (final d in _androidDestinations)
                  NavigationRailDestination(
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selectedIcon),
                    label: Text(d.label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: _androidPage(_index)),
          ],
        ),
      );
    }

    return Scaffold(
      body: _androidPage(_index),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index.clamp(0, 3),
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: [
          for (final d in _androidDestinations)
            NavigationDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon), label: d.label),
        ],
      ),
    );
  }
}

class _Dest {
  const _Dest(this.label, this.icon, this.selectedIcon);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class _WindowsNav extends StatelessWidget {
  const _WindowsNav({
    required this.destinations,
    required this.index,
    required this.extended,
    required this.onSelect,
  });

  final List<_Dest> destinations;
  final int index;
  final bool extended;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: extended ? 216 : 76,
      color: scheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
            child: Row(
              children: [
                Image.asset('assets/images/logo.png', width: 36, height: 36),
                if (extended) ...[
                  const SizedBox(width: 10),
                  Text('智阅', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                ],
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: destinations.length,
              itemBuilder: (context, i) {
                final selected = i == index;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Material(
                    color: selected ? scheme.secondaryContainer : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => onSelect(i),
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: extended ? 14 : 0, vertical: 12),
                        child: Row(
                          mainAxisAlignment: extended ? MainAxisAlignment.start : MainAxisAlignment.center,
                          children: [
                            Icon(
                              selected ? destinations[i].selectedIcon : destinations[i].icon,
                              size: 20,
                              color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant,
                            ),
                            if (extended) ...[
                              const SizedBox(width: 12),
                              Text(
                                destinations[i].label,
                                style: TextStyle(
                                  color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant,
                                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (extended)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('v1.0.0 · 智能 AI 阅卷',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.outline)),
            ),
        ],
      ),
    );
  }
}

class _WindowsToolbar extends StatelessWidget {
  const _WindowsToolbar({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    final now = DateTime.now();
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: 0.5))),
      ),
      child: Row(
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
          const Spacer(),
          Text('${now.year}年${now.month}月${now.day}日',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.outline)),
          const SizedBox(width: 12),
          IconButton(
            tooltip: '设置',
            onPressed: () {},
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
    );
  }
}

class _BootErrorApp extends StatelessWidget {
  const _BootErrorApp({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 48),
                const SizedBox(height: 12),
                const Text('智阅启动失败', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                SelectableText(message, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
