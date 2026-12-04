import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'state/providers.dart';
import 'ui/common/strings.dart';
import 'ui/home/home_shell.dart';
import 'ui/setup/setup_screen.dart';
import 'ui/theme/app_theme.dart';

/// 应用根组件：主题 + 根据配置状态决定进入配置页还是主界面。
class PieNoteApp extends ConsumerWidget {
  const PieNoteApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider).valueOrNull ?? ThemeMode.system;
    return MaterialApp(
      title: S.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: const _StartupGate(),
    );
  }
}

/// 启动画面的停留时长：只要够让第一帧真正光栅化、窗口被 GTK 映射出来即可。
///
/// 太短会在同一帧里被「真实界面」覆盖掉（窗口又要等真实界面画完才映射），
/// 太长则白白推迟主界面。一帧（16.7ms）加一点余量最稳。
const Duration _kSplashFrameDelay = Duration(milliseconds: 32);

/// 启动门禁：先画一帧**不含任何文字**的启动画面，让窗口尽快映射出来，再换真实界面。
///
/// 为什么要两段式：Linux 上「第一次用某个 (字体族, 字重) 排版」会触发一次 fontconfig
/// 候选枚举（发行版把 sans-serif 的 prefer 表撑到上百个族时，实测每组合约 650ms），
/// 首屏 3~5 个组合叠加后，GTK 要 3 秒才收到第一帧、窗口才出现——这段时间用户看到的是
/// 桌面纹丝不动。启动画面里不放 Text / Icon（都在排字体），改用纯色块 + 应用图标位图，
/// 首帧绘制几乎没有成本，窗口 0.3~0.5 秒就能出来，剩下的时间用户看到的是启动画面。
///
/// 根因另有一层修法：runner 会默认指向 `assets/fonts/fonts.conf`（见 linux/runner/main.cc），
/// 把那种枚举压到几十毫秒。这里的兜底是为了用户设了 PIENOTE_SYSTEM_FONTCONFIG=1
/// 或自带字体配置时，依然不会对着空白桌面干等。
class _StartupGate extends StatefulWidget {
  const _StartupGate();

  @override
  State<_StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<_StartupGate> {
  bool _showApp = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(_kSplashFrameDelay, () {
        if (mounted) {
          setState(() => _showApp = true);
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return _showApp ? const _RootGate() : const _StartupSplash();
  }
}

/// 启动门禁：读取配置 → 已配置进入主界面，否则进入配置页。
class _RootGate extends ConsumerWidget {
  const _RootGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configAsync = ref.watch(appConfigProvider);
    return configAsync.when(
      loading: () => const _SplashScreen(),
      error: (error, stackTrace) => const SetupScreen(),
      data: (config) =>
          config.isConfigured ? const HomeShell() : const SetupScreen(),
    );
  }
}

/// 启动第一帧：**不能出现任何文字**（含 Icon，图标字体也要排字体），否则会把这帧的
/// 绘制拖到几百毫秒，窗口映射又跟着推迟。只用色块 + 位图图标。
class _StartupSplash extends StatelessWidget {
  const _StartupSplash();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: Center(
        child: Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(22),
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.asset(
            'assets/branding/app_icon.png',
            width: 72,
            height: 72,
            fit: BoxFit.cover,
            // 图标解码完之前先留纯色块，不阻塞首帧。
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
                frame == null && !wasSynchronouslyLoaded
                    ? const SizedBox.shrink()
                    : child,
          ),
        ),
      ),
    );
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [scheme.primary, scheme.tertiary],
                ),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Icon(Icons.edit_note_rounded, size: 42, color: scheme.onPrimary),
            ),
            const SizedBox(height: 24),
            Text(
              S.appName,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 24),
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            ),
          ],
        ),
      ),
    );
  }
}
