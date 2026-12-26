import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';

import 'api.dart';
import 'extra_api.dart';

// ---------- 本地存储（窗口记忆/设置/收藏分组/签名/隐私/版本号） ----------
class Store {
  // 安卓必须存应用私有 filesDir（升级保留）；旧版落 systemTemp 缓存目录，
  // 升级/清缓存即丢登录。main 启动时经原生通道注入持久目录并迁移旧数据。
  static String? _baseDir;
  static File get _f {
    final base = _baseDir ??
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.systemTemp.path;
    final dir = Directory('$base/.hupuhub');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}/store.json');
  }

  static Future<void> init() async {
    if (Platform.isAndroid) {
      try {
        final dir = await nativeChannel.invokeMethod<String>('appDir');
        if (dir != null && dir.isNotEmpty) {
          final legacy =
              File('${Directory.systemTemp.path}/.hupuhub/store.json');
          _baseDir = dir;
          if (!_f.existsSync() && legacy.existsSync()) {
            try {
              legacy.copySync(_f.path);
            } catch (_) {}
          }
        }
      } catch (_) {}
    }
    load();
  }

  static Map<String, dynamic> data = {};
  static void load() {
    try {
      if (_f.existsSync()) data = m(jsonDecode(_f.readAsStringSync()));
    } catch (_) {}
    // 版本号每启动后延（构建计数）
    data['build'] = i(data['build']) + 1;
    save();
  }

  static void save() {
    try {
      _f.writeAsStringSync(jsonEncode(data));
    } catch (_) {}
  }

  static String get version => kAppVersion;
}

final navigatorKey = GlobalKey<NavigatorState>();
final themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);
bool? _windowDark;

/// Mac 窗口标题栏随 App 主题：深色变黑、浅色变白（原生侧 setWindowDark）。
void syncWindowDark(bool dark) {
  if (_windowDark == dark) return;
  _windowDark = dark;
  nativeChannel.invokeMethod('setWindowDark', dark).catchError((_) => null);
}
final fontScale = ValueNotifier<double>(1.0);
final unread = ValueNotifier<int>(0);
final accountProfile = ValueNotifier<Map<String, String>>({});
final bottomStyle = ValueNotifier<String>('frosted');
final displayMode = ValueNotifier<String>('auto'); // auto/landscape/portrait
final tabSwipeProgress = ValueNotifier<double>(0);
final bottomBarVisible = ValueNotifier<bool>(
    true); // 上滑隐藏底栏，下滑/停下恢复 // 左右滑切频道进度（下划线同步） // frosted 磨砂 / liquid 液态

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = AppHttpOverrides();
  await Store.init();
  bottomStyle.value = s(Store.data['bottomStyle']).isEmpty
      ? 'frosted'
      : s(Store.data['bottomStyle']);
  displayMode.value = s(Store.data['displayMode']).isEmpty
      ? 'auto'
      : s(Store.data['displayMode']);
  HupuApi.cookie = s(Store.data['cookie']);
  // 图片缓存上限 256MB
  PaintingBinding.instance.imageCache.maximumSizeBytes = 256 << 20;
  runApp(const HupuHubApp());
  initWindowMemory();
}


/// 深浅主题共用同一套尺寸（字号/内边距/按钮密度），只换颜色。
/// 根源：旧版两套 ThemeData 手写两遍，暗黑漏了 segmentedButtonTheme
/// 与 chip padding，设置页切换深浅时分段按钮/胶囊大小跳动对不齐。
ThemeData hupuTheme(bool dark) {
  final fg = dark ? const Color(0xFFF2F2F2) : const Color(0xFF191919);
  final sub = dark ? const Color(0xFF9A9AA0) : const Color(0xFF8A8F98);
  final surface = dark ? const Color(0xFF000000) : Colors.white;
  final fill = dark ? const Color(0xFF17171A) : const Color(0xFFF0F1F3);
  final line = dark ? const Color(0xFF1E1E22) : const Color(0xFFE9EAED);
  return ThemeData(
    useMaterial3: true,
    brightness: dark ? Brightness.dark : Brightness.light,
    colorScheme: dark
        ? const ColorScheme.dark(
            primary: Color(kRed),
            onPrimary: Colors.white,
            surface: Color(0xFF000000),
            onSurface: Color(0xFFF2F2F2),
            onSurfaceVariant: Color(0xFF9A9AA0),
            outline: Color(0xFF26262B),
            surfaceContainerHighest: Color(0xFF17171A),
            primaryContainer: Color(0xFF17171A),
            onPrimaryContainer: Color(0xFF9A9AA0),
          )
        : const ColorScheme.light(
            primary: Color(kRed),
            onPrimary: Colors.white,
            surface: Colors.white,
            onSurface: Color(0xFF191919),
            onSurfaceVariant: Color(0xFF8A8F98),
            outline: Color(0xFFE9EAED),
            surfaceContainerHighest: Color(0xFFF0F1F3),
            primaryContainer: Color(0xFFF0F1F3),
            onPrimaryContainer: Color(0xFF8A8F98),
          ),
    scaffoldBackgroundColor: dark ? const Color(0xFF000000) : const Color(0xFFF4F5F7),
    dividerColor: line,
    appBarTheme: AppBarTheme(
      backgroundColor: surface,
      foregroundColor: fg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: 16,
      shape: Border(bottom: BorderSide(color: line, width: 0.5)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: fill,
      selectedColor: const Color(kRed),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: dark ? fg : const Color(0xFF33373D),
      ),
      secondaryLabelStyle: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: Colors.white,
      ),
      checkmarkColor: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      titleTextStyle: TextStyle(fontSize: 15, color: fg, fontWeight: FontWeight.w500),
      subtitleTextStyle: TextStyle(fontSize: 12, color: sub),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        textStyle: WidgetStateProperty.all(
          const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        side: WidgetStateProperty.all(
          BorderSide(color: dark ? const Color(0xFF2E2E33) : const Color(0xFFE0E1E5)),
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? const Color(kRed)
              : surface,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.white
              : (dark ? fg : const Color(0xFF33373D)),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: fill,
      hintStyle: TextStyle(color: dark ? const Color(0xFF8E8E96) : const Color(0xFF868D96), fontSize: 14),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(kRed), width: 1),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: dark ? const Color(0xFF0D0D0F) : Colors.white,
      surfaceTintColor: Colors.transparent,
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: dark ? const Color(0xFF2E2E33) : const Color(0xFFEDEEF0), width: 0.5),
      ),
    ),
  );
}

class HupuHubApp extends StatelessWidget {
  const HupuHubApp({super.key});
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeMode,
      builder: (_, mode, __) => MaterialApp(
        title: 'HupuHub',
        debugShowCheckedModeBanner: false,
        themeMode: mode,
        theme: hupuTheme(false),
        darkTheme: hupuTheme(true),
        builder: (ctx, child) {
          syncWindowDark(mode == ThemeMode.dark ||
              (mode == ThemeMode.system &&
                  MediaQuery.platformBrightnessOf(ctx) == Brightness.dark));
          return ValueListenableBuilder<double>(
          valueListenable: fontScale,
          builder: (_, scale, __) => MediaQuery(
            data: MediaQuery.of(ctx)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: ValueListenableBuilder<String>(
              valueListenable: displayMode,
              // 恒定包裹：跨 760 阈值时若增删 wideCenter，整棵树换位
              // 重建，RootPage/PageView 状态与滚动位置全丢（横竖切换错乱根源）。
              builder: (_, mode, __) =>
                  wideCenter(child!, maxWidth: mode == 'portrait' ? 760 : 1512),
            ),
          ),
          );
        },
        navigatorKey: navigatorKey,
        scrollBehavior: const MaterialScrollBehavior().copyWith(
          dragDevices: {
            PointerDeviceKind.touch,
            PointerDeviceKind.mouse,
            PointerDeviceKind.trackpad,
            PointerDeviceKind.stylus,
          },
        ),
        home: const RootPage(),
      ),
    );
  }
}

// ---------- 宽屏（Mac/Windows）适配 ----------
// 安卓窄屏保持原样；宽屏内容居中限宽、多列卡片，避免手机单列被拉宽显简陋。
bool isWideCtx(BuildContext c) => MediaQuery.sizeOf(c).width >= 900;

/// 横屏（侧边栏）布局判定，与 RootPage 一致：强制横/竖优先，自动看 760 阈值
bool isWideLayout(BuildContext c) => displayMode.value == 'landscape'
    ? true
    : displayMode.value == 'portrait'
        ? false
        : MediaQuery.sizeOf(c).width >= 760;
int feedCols(double w) => w >= 1180 ? 3 : (w >= 820 ? 2 : 1);

Widget wideCenter(Widget child, {double maxWidth = 1280}) => LayoutBuilder(
      builder: (_, c) => Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: c.maxWidth > maxWidth ? maxWidth : c.maxWidth,
          height: c.maxHeight.isFinite ? c.maxHeight : null,
          child: child,
        ),
      ),
    );

/// 帖子流：窄屏单列，宽屏 2/3 列网格（同一批 PostCard，功能不缺）
Widget postFeed(
  List<Post> posts, {
  ScrollController? controller,
  Widget? footer,
  double bottomPad = 112,
}) =>
    LayoutBuilder(
      builder: (_, c) {
        final cols = feedCols(c.maxWidth);
        return CustomScrollView(
          controller: controller,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            if (cols == 1)
              SliverList.builder(
                itemCount: posts.length,
                itemBuilder: (_, n) => PostCard(posts[n]),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisExtent: 132 * MediaQuery.textScalerOf(_).scale(1),
                    crossAxisSpacing: 2,
                    mainAxisSpacing: 2,
                  ),
                  itemCount: posts.length,
                  itemBuilder: (_, n) => PostCard(posts[n], fill: true),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(bottom: bottomPad),
                child: footer ?? const SizedBox.shrink(),
              ),
            ),
          ],
        );
      },
    );

// ---------- 通用组件 ----------
Widget skeletonList() => ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: 6),
      itemCount: 8,
      itemBuilder: (_, __) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 15,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: .22),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(height: 9),
                    Container(
                      height: 15,
                      width: 170,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: .16),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      height: 11,
                      width: 120,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Container(
                width: 108,
                height: 80,
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: .16),
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ],
          ),
        ),
      ),
    );

Widget errorRetry(Object e, VoidCallback retry) => Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.wifi_off_outlined,
              size: 40, color: Color(0xFFB8BCC4)),
          const SizedBox(height: 10),
          const Text('加载失败，请检查网络', style: TextStyle(color: Color(0xFF8A8F98))),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: SelectableText('$e',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: Color(0xFF8A8F98))),
          ),
          const SizedBox(height: 8),
          FilledButton(onPressed: retry, child: const Text('重试')),
        ],
      ),
    );

/// 图片 Provider：字节经 httpFetchBytes 多通道回退加载，
/// 不用框架 NetworkImage 的单通道共享客户端（Windows 图片全灭根源）。
class NetImageProvider extends ImageProvider<NetImageProvider> {
  final String url;
  const NetImageProvider(this.url);
  @override
  Future<NetImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<NetImageProvider>(this);
  @override
  ImageStreamCompleter loadImage(
    NetImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: () async {
        final bytes = await httpFetchBytes(key.url);
        final buffer = await ImmutableBuffer.fromUint8List(bytes);
        return decode(buffer);
      }(),
      scale: 1.0,
      debugLabel: key.url,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is NetImageProvider && other.url == url;
  @override
  int get hashCode => url.hashCode;
}

Widget netImg(String url, {double? w, double? h, BoxFit fit = BoxFit.cover}) {
  Widget placeholder() => Builder(
        builder: (context) => Container(
          width: w,
          height: h,
          color: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xFF17171A)
              : const Color(0xFFF0F1F3),
          alignment: Alignment.center,
          child: (w != null && w >= 36)
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.broken_image_outlined,
                        size: 20, color: Color(0xFFB8BCC4)),
                    if (w >= 80 && (h ?? 0) >= 60)
                      const Text('图片加载失败',
                          style: TextStyle(
                              fontSize: 10, color: Color(0xFFB8BCC4))),
                  ],
                )
              : null,
        ),
      );
  if (url.isEmpty)
    return (w == null && h == null) ? const SizedBox.shrink() : placeholder();
  return Image(
    image: (w == null
            ? NetImageProvider(url)
            : ResizeImage(NetImageProvider(url), width: (w * 3).toInt()))
        as ImageProvider<Object>,
    width: w,
    height: h,
    fit: fit,
    loadingBuilder: (_, child, progress) =>
        progress == null ? child : placeholder(),
    frameBuilder: (_, child, frame, sync) => sync || frame != null
        ? AnimatedOpacity(
            opacity: 1,
            duration: const Duration(milliseconds: 180),
            child: child,
          )
        : placeholder(),
    errorBuilder: (_, __, ___) => placeholder(),
  );
}

/// 官方频道/分区标签栏：白底、黑字、选中红字加粗 + 红色短下划线
Widget officialTabs({
  required List<String> labels,
  required int selected,
  required ValueChanged<int> onTap,
  VoidCallback? onDoubleTapSelected,
  bool expand = false,
  bool selectedBlack = false,
}) =>
    _OfficialTabs(
      labels: labels,
      selected: selected,
      onTap: onTap,
      onDoubleTapSelected: onDoubleTapSelected,
      expand: expand,
      selectedBlack: selectedBlack,
    );

/// 官方标签栏：左右滑页面时频道栏同步滚动跟随，下划线全程滑动，
/// 标签字号/颜色随滑动进度渐变（抄官方滑动动画）
class _OfficialTabs extends StatefulWidget {
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onTap;
  final VoidCallback? onDoubleTapSelected;
  final bool expand;
  final bool selectedBlack;
  const _OfficialTabs({
    required this.labels,
    required this.selected,
    required this.onTap,
    this.onDoubleTapSelected,
    this.expand = false,
    this.selectedBlack = false,
  });
  @override
  State<_OfficialTabs> createState() => _OfficialTabsState();
}

class _OfficialTabsState extends State<_OfficialTabs> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  double _tabW(int n) => widget.labels[n].length * 16.0 + 30;

  void _follow(double prog) {
    if (widget.expand || !_scroll.hasClients) return;
    final pos = (widget.selected + prog).clamp(
      0.0,
      widget.labels.length - 1.0,
    );
    final lo = pos.floor();
    final frac = pos - lo;
    var center = 6.0;
    for (var n = 0; n < lo; n++) {
      center += _tabW(n);
    }
    center += _tabW(lo) / 2;
    if (frac > 0 && lo + 1 < widget.labels.length) {
      center += (_tabW(lo) / 2 + _tabW(lo + 1) / 2) * frac;
    }
    final target = (center - _scroll.position.viewportDimension / 2).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    if ((target - _scroll.offset).abs() > 0.5) _scroll.jumpTo(target);
  }

  Widget _tab(int n, double prog, bool dark) {
    final d = (widget.selected + prog) - n;
    final selT = (1 - d.abs()).clamp(0.0, 1.0);
    final sel = d.abs() < 0.5;
    final base = dark ? const Color(0xFF9A9AA0) : const Color(0xFF4A4F57);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: sel ? widget.onDoubleTapSelected : null,
      onTap: () => widget.onTap(n),
      child: Container(
        width: widget.expand ? null : _tabW(n),
        alignment: Alignment.center,
        padding: EdgeInsets.symmetric(horizontal: widget.expand ? 4 : 0),
        child: Text(
          widget.labels[n],
          maxLines: 1,
          style: TextStyle(
            fontSize: 15 + selT,
            height: 1.2,
            fontWeight: selT > 0.5 ? FontWeight.w700 : FontWeight.w400,
            color: Color.lerp(
              base,
              widget.selectedBlack
                  ? (dark ? Colors.white : const Color(0xFF111318))
                  : const Color(kRed),
              selT,
            ),
          ),
        ),
      ),
    );
  }

  // 唯一一条连续下划线：按滑动进度在相邻标签中心间插值平移+宽度渐变，
  // 不再每标签各画一段（旧实现多段红线断续的根源）
  Widget _underline(double prog, double Function(int) centerOf) {
    final pos = (widget.selected + prog).clamp(
      0.0,
      widget.labels.length - 1.0,
    );
    final lo = pos.floor();
    final hi = (lo + 1).clamp(0, widget.labels.length - 1);
    final frac = pos - lo;
    final center = centerOf(lo) + (centerOf(hi) - centerOf(lo)) * frac;
    double wOf(int n) => widget.labels[n].length * 15.0 + 6;
    final w = wOf(lo) + (wOf(hi) - wOf(lo)) * frac;
    return Positioned(
      left: center - w / 2,
      bottom: 3,
      child: Container(
        width: w,
        height: 3,
        decoration: BoxDecoration(
          color: const Color(kRed),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ValueListenableBuilder<double>(
      valueListenable: tabSwipeProgress,
      builder: (_, prog, __) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _follow(prog));
        return Container(
          height: 42,
          width: double.infinity,
          decoration: BoxDecoration(
            color: dark ? const Color(0xFF050505) : Colors.white,
            border: Border(
              bottom: BorderSide(
                color: dark ? const Color(0xFF1E1E22) : const Color(0xFFE9EAED),
                width: 0.5,
              ),
            ),
          ),
          child: widget.expand
              ? LayoutBuilder(
                  builder: (_, c) {
                    final cell = c.maxWidth / widget.labels.length;
                    return Stack(
                      children: [
                        Row(
                          children: [
                            for (var n = 0; n < widget.labels.length; n++)
                              Expanded(child: _tab(n, prog, dark)),
                          ],
                        ),
                        _underline(prog, (n) => cell * n + cell / 2),
                      ],
                    );
                  },
                )
              : SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Stack(
                    children: [
                      Row(
                        children: [
                          for (var n = 0; n < widget.labels.length; n++)
                            _tab(n, prog, dark),
                        ],
                      ),
                      _underline(prog, (n) {
                        var x = 0.0;
                        for (var k = 0; k < n; k++) {
                          x += _tabW(k);
                        }
                        return x + _tabW(n) / 2;
                      }),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

/// 官方小徽标（置顶/精华/首发等）
Widget officialBadge(String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: const Color(kRed).withValues(alpha: .09),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          height: 1.25,
          color: Color(kRed),
          fontWeight: FontWeight.w600,
        ),
      ),
    );

class PostCard extends StatelessWidget {
  final Post post;
  final bool fill;
  const PostCard(this.post, {super.key, this.fill = false});
  @override
  Widget build(BuildContext context) {
    if (post.tid.startsWith('hot:')) return _hotCard(context);
    final meta = post.author;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        hoverColor: const Color(kRed).withValues(alpha: 0.04),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            // 热榜话题无帖子详情，点进搜索该话题的相关帖子
            builder: (_) => post.tid.startsWith('hot:')
                ? SearchPage(initialQuery: post.title)
                : PostPage(post),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 13, 16, 12),
          child: Row(
            crossAxisAlignment:
                fill ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (post.pinned || post.label.isNotEmpty) ...[
                      officialBadge(post.pinned ? '置顶' : post.label),
                      const SizedBox(height: 6),
                    ],
                    Text(
                      post.title,
                      style: const TextStyle(
                        fontSize: 16.5,
                        height: 1.38,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: fill ? 2 : 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (fill) const Spacer() else const SizedBox(height: 9),
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              if (meta.isNotEmpty)
                                Flexible(
                                  child: Text(
                                    meta,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF868D96),
                                    ),
                                  ),
                                ),
                              if (post.time.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Text(
                                  post.time,
                                  maxLines: 1,
                                  softWrap: false,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF868D96),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (!post.tid.startsWith('hot:')) ...[
                          const SizedBox(width: 12),
                          const Icon(
                            Icons.mode_comment_outlined,
                            size: 13,
                            color: Color(0xFF8A9099),
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '${post.replies}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF868D96),
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Icon(
                            Icons.thumb_up_outlined,
                            size: 13,
                            color: Color(0xFF8A9099),
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '${post.lights}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF868D96),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (post.img.isNotEmpty) ...[
                const SizedBox(width: 14),
                Align(
                  alignment: Alignment.topCenter,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                        width: 108,
                        child: AspectRatio(
                            aspectRatio: 4 / 3,
                            child: netImg(post.img, w: 108, h: 81))),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
  /// 热榜纯文字卡片：左大排名数字，中话题名+热度条，右热度数值。
  /// 无配图也不空，优雅不花哨；前三名虎扑红，其余深灰（暗黑提亮）。
  Widget _hotCard(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final rank = post.hotRank;
    final heat = post.hotHeat;
    final rankColor = rank > 0 && rank <= 3
        ? const Color(kRed)
        : (dark ? const Color(0xFF9AA3AE) : const Color(0xFF6B7280));
    final heatText = heat >= 10000
        ? '${(heat / 10000).toStringAsFixed(1)}万'
        : '$heat';
    // 热度条：以 1000 万为满格的平方根刻度，低热度也看得见差距
    final frac = heat <= 0
        ? 0.0
        : (heat / 10000000).clamp(0.0, 1.0);
    final barFrac = frac <= 0 ? 0.0 : (frac * frac + 2 * frac) / 3;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        hoverColor: const Color(kRed).withValues(alpha: 0.04),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => SearchPage(initialQuery: post.title),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 46,
                child: Text(
                  rank > 0 ? '$rank' : '—',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: rank >= 10 ? 26 : 30,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                    color: rankColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      post.title,
                      style: const TextStyle(
                        fontSize: 16.5,
                        height: 1.38,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 9),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: barFrac.clamp(0.04, 1.0),
                        minHeight: 5,
                        backgroundColor: dark
                            ? const Color(0xFF26262B)
                            : const Color(0xFFF0F1F3),
                        valueColor: AlwaysStoppedAnimation(
                          const Color(kRed).withValues(
                              alpha: rank > 0 && rank <= 3 ? 0.9 : 0.45),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.local_fire_department,
                          size: 15,
                          color: const Color(kRed)
                              .withValues(alpha: 0.85)),
                      const SizedBox(width: 3),
                      Text(
                        heatText,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: dark
                              ? const Color(0xFFE8ECF1)
                              : const Color(0xFF2F3640),
                          fontFeatures: const [
                            FontFeature.tabularFigures()
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    '热度',
                    style: TextStyle(
                      fontSize: 11,
                      color: Color(0xFF868D96),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

}

/// 右滑返回提示（边缘右滑出现红色胶囊箭头）
class SwipeBack extends StatefulWidget {
  final Widget child;
  const SwipeBack({super.key, required this.child});
  @override
  State<SwipeBack> createState() => _SwipeBackState();
}

class _SwipeBackState extends State<SwipeBack> {
  double _dx = 0;
  bool _tracking = false;
  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: (d) {
            _tracking = d.localPosition.dx < 48;
            _dx = 0;
          },
          onHorizontalDragUpdate: (d) {
            if (!_tracking) return;
            setState(() => _dx = (_dx + d.delta.dx).clamp(0, 120));
          },
          onHorizontalDragEnd: (_) {
            if (_tracking && _dx > 70 && Navigator.canPop(context)) {
              Navigator.pop(context);
            }
            setState(() {
              _dx = 0;
              _tracking = false;
            });
          },
          child: widget.child,
        ),
        if (_tracking && _dx > 2)
          Positioned(
            left: (_dx / 120 * 18).clamp(0, 18),
            top: MediaQuery.of(context).size.height / 2 - 36,
            child: IgnorePointer(
              child: Opacity(
                opacity: (0.9 + _dx / 120 * 0.1).clamp(0, 1),
                child: Container(
                  width: 44,
                  height: 72,
                  decoration: BoxDecoration(
                    color: const Color(kRed),
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: const [
                      BoxShadow(color: Colors.black26, blurRadius: 8),
                    ],
                  ),
                  child: const Icon(
                    Icons.chevron_left,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 双击顶栏回顶部（全端）：在当前页元素树里找可见的纵向滚动区，
/// 选滚动最深的一个平滑回顶。用 Listener 手工判双击，不进手势竞技场，
/// 顶栏按钮单击不延迟；返回键区（左 56）不触发。
DateTime _lastTopBarTap = DateTime.fromMillisecondsSinceEpoch(0);

void scrollPageToTop(BuildContext context) {
  final screen = MediaQuery.sizeOf(context);
  ScrollPosition? best;
  var bestScore = -1.0;
  void visit(Element e) {
    if (e.widget is Scrollable) {
      final st = (e as StatefulElement).state;
      if (st is ScrollableState) {
        final pos = st.position;
        final ro = e.renderObject;
        if (pos.axis == Axis.vertical &&
            pos.hasContentDimensions &&
            pos.pixels > 0 &&
            ro is RenderBox &&
            ro.hasSize &&
            ro.size.height > 200) {
          final topLeft = ro.localToGlobal(Offset.zero);
          final visible = topLeft.dy < screen.height &&
              topLeft.dy + ro.size.height > 0 &&
              topLeft.dx < screen.width &&
              topLeft.dx + ro.size.width > 0;
          if (visible) {
            final score = pos.pixels + ro.size.height;
            if (score > bestScore) {
              bestScore = score;
              best = pos;
            }
          }
        }
      }
    }
    e.visitChildren(visit);
  }

  (context as Element).visitChildren(visit);
  best?.animateTo(
    0,
    duration: const Duration(milliseconds: 380),
    curve: Curves.easeOutCubic,
  );
}

PreferredSizeWidget topBar(
  BuildContext context,
  String title, {
  List<Widget>? actions,
}) {
  return PreferredSize(
    preferredSize: const Size.fromHeight(46),
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        if (e.localPosition.dx < 56) return;
        final now = DateTime.now();
        if (now.difference(_lastTopBarTap).inMilliseconds < 350) {
          _lastTopBarTap = DateTime.fromMillisecondsSinceEpoch(0);
          scrollPageToTop(context);
        } else {
          _lastTopBarTap = now;
        }
      },
      child: AppBar(
        toolbarHeight: 46,
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: actions,
      ),
    ),
  );
}

// ---------- 左右滑动切换顶栏频道/标签（页面跟随手指丝滑过渡） ----------
class TabSwipe extends StatefulWidget {
  final Widget child;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;
  const TabSwipe({super.key, required this.child, this.onPrev, this.onNext});
  @override
  State<TabSwipe> createState() => _TabSwipeState();
}

class _TabSwipeState extends State<TabSwipe>
    with SingleTickerProviderStateMixin {
  double _offset = 0;
  double _from = 0;
  double _to = 0;
  bool _followTabs = true; // 切页后下划线已到新标签，不再跟随位移
  late final AnimationController _anim = AnimationController(vsync: this)
    ..addListener(() {
      if (!mounted) return;
      final t = Curves.easeOutCubic.transform(_anim.value);
      setState(() => _offset = _from + (_to - _from) * t);
      if (_followTabs) {
        final w = MediaQuery.of(context).size.width;
        tabSwipeProgress.value = (-_offset / w).clamp(-1.0, 1.0);
      }
    });

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  // 单段连续动画：时长按剩余距离/速度算，无停顿、无吸附等待
  void _animateTo(double target, {double velocity = 0}) {
    _from = _offset;
    _to = target;
    final dist = (target - _offset).abs();
    final speed = velocity.abs() > 900 ? velocity.abs() : 1600.0;
    final ms = (dist / speed * 1000).clamp(120.0, 280.0).round();
    _anim.duration = Duration(milliseconds: ms);
    _anim.forward(from: 0);
  }

  void _onUpdate(DragUpdateDetails d) {
    _anim.stop();
    _followTabs = true;
    var next = _offset + d.delta.dx; // 1:1 跟随手指，不封顶
    if ((next > 0 && widget.onPrev == null) ||
        (next < 0 && widget.onNext == null)) {
      next = _offset + d.delta.dx * 0.35; // 到边阻尼
    }
    final w = MediaQuery.of(context).size.width;
    setState(() => _offset = next.clamp(-w, w));
    tabSwipeProgress.value = (-_offset / w).clamp(-1.0, 1.0);
  }

  void _onEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final width = MediaQuery.of(context).size.width;
    final goNext = (_offset < -48 || v < -260) && widget.onNext != null;
    final goPrev = (_offset > 48 || v > 260) && widget.onPrev != null;
    if (!goNext && !goPrev) {
      _animateTo(0, velocity: v);
      return;
    }
    // 松手立即切页：新页从对侧同方向连续滑入，
    // 起点保留当前位移量，整段手势+动画一气呵成，不停顿
    if (goNext) {
      widget.onNext!.call();
      _offset = width + _offset; // _offset 为负，新页已滑入相应距离
    } else {
      widget.onPrev!.call();
      _offset = -width + _offset;
    }
    tabSwipeProgress.value = 0;
    _followTabs = false;
    setState(() {});
    _animateTo(0, velocity: v);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: _onUpdate,
      onHorizontalDragEnd: _onEnd,
      onHorizontalDragCancel: () => _animateTo(0),
      child: Transform.translate(
        offset: Offset(_offset, 0),
        child: widget.child,
      ),
    );
  }
}

// ---------- 浏览历史（按账号隔离，上限 300） ----------
String historyKey() =>
    'history_${ExtraApi.uid.isEmpty ? 'guest' : ExtraApi.uid}';

void recordHistory(Post post) {
  final list = List.of(Store.data[historyKey()] as List? ?? []);
  list.removeWhere((e) => s(m(e)['tid']) == post.tid);
  list.insert(0, {
    'tid': post.tid,
    'title': post.title,
    'img': post.img,
    'author': post.author,
    'label': post.label,
    'time': DateTime.now().millisecondsSinceEpoch,
  });
  Store.data[historyKey()] = list.take(300).toList();
  Store.save();
}

// ---------- 原生通道（安卓选图/网页登录，零依赖） ----------
const nativeChannel = MethodChannel('hupuhub/native');

Future<List<List<int>>> pickImagesNative() async {
  try {
    final r = await nativeChannel.invokeListMethod<dynamic>('pickImages');
    if (r == null) return [];
    return r.map((e) => (e as List).cast<int>()).toList();
  } catch (_) {
    return [];
  }
}

Future<String> webLoginNative() async {
  try {
    return await nativeChannel.invokeMethod<String>('webLogin') ?? '';
  } catch (_) {
    return '';
  }
}

void snack(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

// ---------- 虎扑经典表情 ----------
const hupuEmojis = <(String, String)>[
  ('滑稽', '😏'),
  ('奸笑', '😈'),
  ('捂脸', '🤦'),
  ('狗头', '🐶'),
  ('doge', '🐕'),
  ('吃瓜', '🍉'),
  ('点赞', '👍'),
  ('哭笑', '😂'),
  ('大哭', '😭'),
  ('偷笑', '🤭'),
  ('坏笑', '😼'),
  ('尴尬', '😅'),
  ('无语', '😑'),
  ('惊讶', '😲'),
  ('愤怒', '😡'),
  ('鄙视', '🙄'),
  ('害羞', '☺️'),
  ('得意', '😎'),
  ('疑问', '🤔'),
  ('汗', '💦'),
  ('晕', '😵'),
  ('吐', '🤮'),
  ('爱心', '❤️'),
  ('火', '🔥'),
  ('玫瑰', '🌹'),
  ('啤酒', '🍺'),
  ('篮球', '🏀'),
  ('足球', '⚽'),
  ('666', '6️⃣'),
  ('跪了', '🧎'),
  ('抱拳', '🙏'),
  ('握手', '🤝'),
  ('鼓掌', '👏'),
  ('加油', '💪'),
  ('睡', '😴'),
  ('钱', '💰'),
];

Future<void> showEmojiPicker(
  BuildContext context,
  TextEditingController ctrl,
) async {
  await showModalBottomSheet<void>(
    context: context,
    builder: (_) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '虎扑表情',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 12),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 6,
                mainAxisExtent: 56,
              ),
              itemCount: hupuEmojis.length,
              itemBuilder: (_, n) => InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  final marker = '[${hupuEmojis[n].$1}]';
                  final sel = ctrl.selection;
                  final text = ctrl.text;
                  if (sel.isValid) {
                    ctrl.text = text.replaceRange(sel.start, sel.end, marker);
                    ctrl.selection = TextSelection.collapsed(
                      offset: sel.start + marker.length,
                    );
                  } else {
                    ctrl.text = text + marker;
                  }
                },
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      hupuEmojis[n].$2,
                      style: const TextStyle(fontSize: 22),
                    ),
                    Text(
                      hupuEmojis[n].$1,
                      style: const TextStyle(
                        fontSize: 10,
                        color: Color(0xFF868D96),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// 页面保活：PageView 滑动过渡时各板块状态/滚动位置不丢
class _KeepAlive extends StatefulWidget {
  final Widget child;
  const _KeepAlive({required this.child});
  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

// ---------- Windows 窗口大小/位置记忆（Win32 FFI，零第三方依赖） ----------
void initWindowMemory() {
  if (!Platform.isWindows) return;
  try {
    final user32 = ffi.DynamicLibrary.open('user32.dll');
    final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
    final heap = kernel32.lookupFunction<ffi.IntPtr Function(), int Function()>(
        'GetProcessHeap')();
    final heapAlloc = kernel32.lookupFunction<
        ffi.Pointer<ffi.Uint8> Function(ffi.IntPtr, ffi.Uint32, ffi.UintPtr),
        ffi.Pointer<ffi.Uint8> Function(int, int, int)>('HeapAlloc');
    ffi.Pointer<ffi.Uint8> alloc(int bytes) => heapAlloc(heap, 8, bytes);
    // 窗口类名 UTF-16
    const cls = 'FLUTTER_RUNNER_WIN32_WINDOW';
    final clsPtr = alloc((cls.length + 1) * 2).cast<ffi.Uint16>();
    for (var n = 0; n < cls.length; n++) {
      clsPtr[n] = cls.codeUnitAt(n);
    }
    final findWindow = user32.lookupFunction<
        ffi.IntPtr Function(ffi.Pointer<ffi.Uint16>, ffi.Pointer<ffi.Uint16>),
        int Function(
          ffi.Pointer<ffi.Uint16>,
          ffi.Pointer<ffi.Uint16>,
        )>('FindWindowW');
    final getRect = user32.lookupFunction<
        ffi.Int32 Function(ffi.IntPtr, ffi.Pointer<ffi.Int32>),
        int Function(int, ffi.Pointer<ffi.Int32>)>('GetWindowRect');
    final setPos = user32.lookupFunction<
        ffi.Int32 Function(
          ffi.IntPtr,
          ffi.IntPtr,
          ffi.Int32,
          ffi.Int32,
          ffi.Int32,
          ffi.Int32,
          ffi.Uint32,
        ),
        int Function(int, int, int, int, int, int, int)>('SetWindowPos');
    final isZoomed = user32.lookupFunction<ffi.Int32 Function(ffi.IntPtr),
        int Function(int)>('IsZoomed');
    final rect = alloc(16).cast<ffi.Int32>();
    int hwnd() => findWindow(clsPtr, ffi.nullptr);
    // 启动恢复
    Timer(const Duration(milliseconds: 600), () {
      final saved = Store.data['winRect'];
      final h = hwnd();
      if (h == 0 || saved is! List || saved.length != 4) return;
      final v = saved.map((e) => i(e)).toList();
      if (v[2] >= 420 && v[3] >= 360 && v[2] <= 7680 && v[3] <= 4320) {
        setPos(h, 0, v[0], v[1], v[2], v[3], 0x0004); // SWP_NOZORDER
      }
    });
    // 周期保存（最大化时不覆盖）
    List<int> last = [];
    Timer.periodic(const Duration(seconds: 2), (_) {
      final h = hwnd();
      if (h == 0 || isZoomed(h) != 0) return;
      if (getRect(h, rect) == 0) return;
      final v = [rect[0], rect[1], rect[2] - rect[0], rect[3] - rect[1]];
      if (v[2] < 420 || v[3] < 360) return;
      if (v.toString() != last.toString()) {
        last = v;
        Store.data['winRect'] = v;
        Store.save();
      }
    });
  } catch (_) {}
}

// ---------- 根（侧边栏/底部栏 + 快捷键 + 保活） ----------
class RootPage extends StatefulWidget {
  const RootPage({super.key});
  @override
  State<RootPage> createState() => _RootPageState();
}

class _RootPageState extends State<RootPage> {
  int _index = 0;
  final _history = <int>[]; // 板块访问历史：系统返回回上一界面而非桌面
  Timer? _unreadTimer;
  Timer? _barTimer;
  final _pageCtrl = PageController();
  bool? _lastWide;

  void _go(int n, {bool record = true}) {
    if (n == _index) return;
    if (record) _history.add(_index);
    setState(() => _index = n);
    if (_pageCtrl.hasClients) {
      _pageCtrl.animateToPage(
        n,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _refreshUnread();
    _refreshProfile();
    _unreadTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _refreshUnread(),
    );
  }

  Future<void> _refreshProfile() async {
    if (!ExtraApi.loggedIn) return;
    try {
      final p = await ExtraApi.myProfile();
      if (p.isNotEmpty) accountProfile.value = p;
    } catch (_) {}
  }

  Future<void> _refreshUnread() async {
    final uid = ExtraApi.uid;
    final count = await ExtraApi.unreadCount();
    if (mounted && uid == ExtraApi.uid) unread.value = count;
  }

  @override
  void dispose() {
    _unreadTimer?.cancel();
    _barTimer?.cancel();
    _pageCtrl.dispose();
    super.dispose();
  }

  final _pages = const [
    HomePage(),
    DiscoverPage(),
    ScorePage(),
    ProfilePage(),
    SettingsPage(),
  ];
  static const _labels = ['首页', '发现', '评分', '我的', '设置'];
  static const _icons = [
    Icons.home_outlined,
    Icons.explore_outlined,
    Icons.star_outline,
    Icons.person_outline,
    Icons.settings_outlined,
  ];
  static const _iconsOn = [
    Icons.home,
    Icons.explore,
    Icons.star,
    Icons.person,
    Icons.settings,
  ];

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: displayMode,
        builder: (ctx, mode, __) => _build(ctx, mode),
      );

  Widget _build(BuildContext context, String mode) {
    final screenW = MediaQuery.of(context).size.width;
    // 自动：窗口宽度低于 760 自动竖屏（底栏），达到阈值横屏（侧边栏）
    final wide = isWideLayout(context);
    // 宽屏侧栏上下排列，页面须上下滑动；竖屏底栏左右排列，页面左右
    // 滑动。横竖切换改变 PageView 轴向后，下一帧把控制器校准回当前
    // 板块，避免旧轴向像素偏移换算到新轴向造成错位。
    if (_lastWide != null && _lastWide != wide) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageCtrl.hasClients) _pageCtrl.jumpToPage(_index);
      });
    }
    _lastWide = wide;
    final rail = wide && screenW < 760;
    final sidebarW = rail ? 76.0 : 212.0;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final body = NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.axis != Axis.vertical) return false;
        if (n is UserScrollNotification) {
          // 上滑（内容向末尾滚）隐藏，下滑恢复
          if (n.direction == ScrollDirection.reverse) {
            bottomBarVisible.value = false;
          } else if (n.direction == ScrollDirection.forward) {
            bottomBarVisible.value = true;
          }
        }
        // 滑动停下后底栏再次出现
        _barTimer?.cancel();
        _barTimer = Timer(const Duration(milliseconds: 800), () {
          bottomBarVisible.value = true;
        });
        return false;
      },
      child: PageView.builder(
        controller: _pageCtrl,
        scrollDirection: wide ? Axis.vertical : Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: _pages.length,
        itemBuilder: (_, n) => _KeepAlive(child: _pages[n]),
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          final nav = navigatorKey.currentState;
          if (nav != null && nav.canPop()) nav.pop();
        },
        for (var n = 0; n < 5; n++)
          SingleActivator(
            LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + n),
            meta: true,
          ): () => _go(n),
        for (var n = 0; n < 5; n++)
          SingleActivator(
            LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + n),
            control: true,
          ): () => _go(n),
      },
      child: Focus(
        autofocus: true,
        child: PopScope(
          // 六板块是单路由 Tab，系统返回默认直接退出到桌面；
          // 有板块历史先回上一界面，回到首页后再按才退出。
          canPop: _history.isEmpty && _index == 0,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_history.isNotEmpty) {
              _go(_history.removeLast(), record: false);
            } else if (_index != 0) {
              _go(0, record: false);
            }
          },
          child: Scaffold(
            // 结构恒定（Stack+Row+侧栏容器+Expanded 永远在位），横竖
            // 切换只改宽度/显隐。旧实现 wide 与窄屏是两棵不同结构的树，
            // 切换时 body 换位重建：PageView 回到第 0 页而 _index 不变、
            // 各列表滚动位置丢失，表现为位置错乱。底栏改 Stack 悬浮层，
            // 不再增删 bottomNavigationBar 改变 body 高度。
            body: Stack(
              children: [
                Row(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      width: wide ? sidebarW : 0,
                      color: dark ? const Color(0xFF050505) : Colors.white,
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.centerLeft,
                          minWidth: sidebarW,
                          maxWidth: sidebarW,
                          child: wide
                              ? Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          16, 20, 16, 12),
                                      child: Row(
                                        children: [
                                          ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            child: Image.asset(
                                              'assets/icon.png',
                                              width: 36,
                                              height: 36,
                                            ),
                                          ),
                                          if (!rail) const SizedBox(width: 10),
                                          if (!rail)
                                            const Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  'HupuHub',
                                                  style: TextStyle(
                                                    fontSize: 17,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                                Text(
                                                  'Flutter 版',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: Color(0xFF868D96),
                                                  ),
                                                ),
                                              ],
                                            ),
                                        ],
                                      ),
                                    ),
                                    for (var n = 0; n < 5; n++) ...[
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 5,
                                        ),
                                        child: ListTile(
                                          minTileHeight: 52,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                  horizontal: 12),
                                          hoverColor: const Color(kRed)
                                              .withValues(alpha: 0.07),
                                          leading: ValueListenableBuilder<int>(
                                            valueListenable: unread,
                                            builder: (_, v, __) => Badge(
                                              isLabelVisible: n == 3 && v > 0,
                                              label:
                                                  Text(v > 99 ? '99+' : '$v'),
                                              child: Container(
                                                width: 36,
                                                height: 36,
                                                decoration: BoxDecoration(
                                                  borderRadius:
                                                      BorderRadius.circular(11),
                                                  // 图标无红色大方块底，选中只靠胶囊高亮+红图标
                                                  gradient: LinearGradient(
                                                          colors: dark
                                                              ? const [
                                                                  Color(
                                                                      0xFF2A2A30),
                                                                  Color(
                                                                      0xFF1B1B20),
                                                                ]
                                                              : const [
                                                                  Color(
                                                                      0xFFF4F5F7),
                                                                  Color(
                                                                      0xFFE8EAEE),
                                                                ]),
                                                  border: Border.all(
                                                    color: (dark
                                                            ? Colors.white
                                                                .withValues(
                                                                    alpha: 0.10)
                                                            : Colors.black
                                                                .withValues(
                                                                    alpha:
                                                                        0.06)),
                                                  ),
                                                  boxShadow: [
                                                    BoxShadow(
                                                      color: Colors.black
                                                              .withValues(
                                                                  alpha: 0.06),
                                                      blurRadius: 6,
                                                      offset:
                                                          const Offset(0, 2),
                                                    ),
                                                  ],
                                                ),
                                                child: Icon(
                                                  _index == n
                                                      ? _iconsOn[n]
                                                      : _icons[n],
                                                  size: 21,
                                                  color: _index == n
                                                      ? const Color(kRed)
                                                      : (dark
                                                          ? const Color(
                                                              0xFFC9CDD4)
                                                          : const Color(
                                                              0xFF4A5058)),
                                                ),
                                              ),
                                            ),
                                          ),
                                          title: rail
                                              ? null
                                              : Text(_labels[n],
                                                  style: TextStyle(
                                                    fontSize: 14.5,
                                                    letterSpacing: 4,
                                                    fontWeight: _index == n
                                                        ? FontWeight.w800
                                                        : FontWeight.w600,
                                                    color: _index == n
                                                        ? const Color(kRed)
                                                        : null,
                                                  )),
                                          selected: _index == n,
                                          // 胶囊高亮：选中/悬停整行圆角胶囊
                                          selectedTileColor: const Color(kRed)
                                              .withValues(alpha: 0.12),
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          onTap: () => _go(n),
                                        ),
                                      ),
                                      // 选项间优雅分割：两端渐隐的发丝线
                                      if (n < 4)
                                        Container(
                                          height: 1,
                                          margin: EdgeInsets.symmetric(
                                              horizontal: rail ? 20 : 24,
                                              vertical: 1),
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(colors: [
                                              Colors.transparent,
                                              (dark
                                                      ? Colors.white
                                                      : Colors.black)
                                                  .withValues(alpha: 0.14),
                                              Colors.transparent,
                                            ]),
                                          ),
                                        ),
                                    ],
                                    const Spacer(),
                                    _SidebarAccountCard(
                                      rail: rail,
                                      dark: dark,
                                      onTap: () => _go(3),
                                    ),
                                    if (!rail)
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                            20, 10, 20, 0),
                                        child: Text(
                                          '⌘1–5 切换 · Esc 返回',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: dark
                                                ? const Color(0xFF8E8E96)
                                                : const Color(0xFF9AA0A8),
                                          ),
                                        ),
                                      ),
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          20, 2, 20, 14),
                                      child: Text(
                                        rail ? '' : 'v${Store.version}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0xFF868D96),
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ),
                    // 优雅分割线：0.5 细线 + 低对比色，不再大黑线
                    VerticalDivider(
                      width: wide ? 0.5 : 0,
                      thickness: 0.5,
                      color: dark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.06),
                    ),
                    Expanded(
                      child: wideCenter(body, maxWidth: wide ? 1280 : 760),
                    ),
                  ],
                ),
                if (!wide)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: _GlassBottomBar(index: _index, onSelect: _go),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 侧边栏底部账号卡：发丝线分隔 + 头像描边环 + 昵称/等级胶囊，
/// 未登录右侧红色「登录」胶囊，未读数并入副行，点击进「我的」
class _SidebarAccountCard extends StatelessWidget {
  final bool rail;
  final bool dark;
  final VoidCallback onTap;
  const _SidebarAccountCard(
      {required this.rail, required this.dark, required this.onTap});
  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<Map<String, String>>(
        valueListenable: accountProfile,
        builder: (_, p, __) => ValueListenableBuilder<int>(
          valueListenable: unread,
          builder: (_, unreadCount, __) {
            final loggedIn = ExtraApi.loggedIn;
            final name = !loggedIn
                ? '未登录'
                : ((p['name'] ?? '').isEmpty ? '已登录' : p['name']!);
            final level = loggedIn ? (p['level'] ?? '') : '';
            final sub = !loggedIn
                ? '登录后同步关注与消息'
                : [
                    if ((p['fans'] ?? '').isNotEmpty) '粉丝 ${p['fans']}',
                    if (unreadCount > 0)
                      '未读 ${unreadCount > 99 ? '99+' : unreadCount}',
                  ].join(' · ');
            final avatar = Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: const Color(kRed).withValues(alpha: 0.35),
                  width: 1.2,
                ),
              ),
              child: CircleAvatar(
                radius: rail ? 17 : 19,
                backgroundColor:
                    dark ? const Color(0xFF26262B) : const Color(0xFFF0F1F3),
                backgroundImage: (p['avatar'] ?? '').isEmpty
                    ? null
                    : NetImageProvider(p['avatar']!),
                child: (p['avatar'] ?? '').isEmpty
                    ? Icon(Icons.person,
                        color: dark
                            ? const Color(0xFF8E8E96)
                            : const Color(0xFF9AA0A8),
                        size: 20)
                    : null,
              ),
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  height: 0.5,
                  margin: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [
                      Colors.transparent,
                      (dark ? Colors.white : Colors.black)
                          .withValues(alpha: 0.10),
                      Colors.transparent,
                    ]),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: rail ? 8 : 10),
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      hoverColor: const Color(kRed).withValues(alpha: 0.05),
                      onTap: onTap,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                            horizontal: rail ? 6 : 10, vertical: 10),
                        child: rail
                            ? Center(
                                child: Badge(
                                  isLabelVisible: unreadCount > 0,
                                  label: Text(unreadCount > 99
                                      ? '99+'
                                      : '$unreadCount'),
                                  child: avatar,
                                ),
                              )
                            : Row(
                                children: [
                                  Badge(
                                    isLabelVisible: unreadCount > 0,
                                    label: Text(unreadCount > 99
                                        ? '99+'
                                        : '$unreadCount'),
                                    child: avatar,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                      fontSize: 14,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      height: 1.2)),
                                            ),
                                            if (level.isNotEmpty) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 1.5),
                                                decoration: BoxDecoration(
                                                  color: const Color(kRed)
                                                      .withValues(alpha: 0.10),
                                                  borderRadius:
                                                      BorderRadius.circular(99),
                                                ),
                                                child: Text(level,
                                                    style: const TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: Color(kRed),
                                                        height: 1.2)),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(sub.isEmpty ? '查看我的主页' : sub,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontSize: 11,
                                                color: Color(0xFF868D96),
                                                height: 1.2)),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  if (!loggedIn)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: const Color(kRed),
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                      child: const Text('登录',
                                          style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white,
                                              height: 1.2)),
                                    )
                                  else
                                    const Icon(Icons.chevron_right,
                                        size: 18, color: Color(0xFF9AA0A8)),
                                ],
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );
}

/// 悬浮玻璃底栏：独立 StatefulWidget，滑动时只重建底栏本身，
/// 不重建 RootPage/PageView（旧实现每帧 setState 重建全部页面致卡顿）；
/// 单一 pan 手势接管（旧实现长按+横拖+子 InkWell 点击三方竞技致触控失效），
/// 按下即跟随，滑到哪里松手就切到哪个界面，轻点同样生效。
class _GlassBottomBar extends StatefulWidget {
  final int index;
  final ValueChanged<int> onSelect;
  const _GlassBottomBar({required this.index, required this.onSelect});
  @override
  State<_GlassBottomBar> createState() => _GlassBottomBarState();
}

class _GlassBottomBarState extends State<_GlassBottomBar> {
  static const _labels = ['首页', '发现', '评分', '我的', '设置'];
  static const _icons = [
    Icons.home_outlined,
    Icons.explore_outlined,
    Icons.star_outline,
    Icons.person_outline,
    Icons.settings_outlined,
  ];
  static const _iconsOn = [
    Icons.home,
    Icons.explore,
    Icons.star,
    Icons.person,
    Icons.settings,
  ];
  double _lensPos = -10;
  int _lensIndex = 0;
  bool _active = false;
  double _dx = 0;
  double _width = 1;

  void _pick(double dx) {
    _dx = dx;
    final itemW = _width / 5;
    final n = (dx / itemW).floor().clamp(0, 4);
    if (n != _lensIndex && _active) HapticFeedback.selectionClick();
    setState(() {
      _active = true;
      _lensIndex = n;
      _lensPos = (dx / itemW - 0.5).clamp(-0.5, 4.5);
    });
  }

  void _end() {
    if (!_active) return;
    final target = (_dx / (_width / 5)).floor().clamp(0, 4);
    setState(() {
      _active = false;
      _lensIndex = target;
      _lensPos = target.toDouble();
    });
    widget.onSelect(target); // 滑到哪里松手，就切到哪个界面
  }

  void _cancel() {
    if (_active) setState(() => _active = false);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ValueListenableBuilder<bool>(
      valueListenable: bottomBarVisible,
      builder: (_, visible, child) => AnimatedSlide(
        offset: visible ? Offset.zero : const Offset(0, 1.7),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 240),
          child: IgnorePointer(ignoring: !visible, child: child),
        ),
      ),
      child: ValueListenableBuilder<String>(
        valueListenable: bottomStyle,
        builder: (_, style, __) => SafeArea(
          top: false,
          // 五格后缩短底栏：限宽 360 居中，两侧留白更优雅，
          // 宽窗竖屏也不再拉满整屏。
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(28),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: style == 'liquid' ? 28 : 18,
                      sigmaY: style == 'liquid' ? 28 : 18,
                    ),
                    child: Container(
                      height: 64,
                      decoration: BoxDecoration(
                        color: style == 'liquid'
                            ? null
                            : (dark ? Colors.black : Colors.white)
                                .withValues(alpha: 0.82),
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: style == 'liquid' ? 0.65 : 0.35,
                          ),
                          width: style == 'liquid' ? 1.2 : 1,
                        ),
                        gradient: style == 'liquid'
                            ? LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Colors.white.withValues(alpha: 0.35),
                                  Colors.white.withValues(alpha: 0.05),
                                  const Color(kRed).withValues(alpha: 0.08),
                                ],
                              )
                            : null,
                        boxShadow: const [
                          BoxShadow(
                            color: Colors.black26,
                            blurRadius: 16,
                            offset: Offset(0, 6),
                          ),
                        ],
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          _width = constraints.maxWidth;
                          final itemW = _width / 5;
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onPanDown: (d) => _pick(d.localPosition.dx),
                            onPanUpdate: (d) => _pick(d.localPosition.dx),
                            onPanEnd: (_) => _end(),
                            onPanCancel: _cancel,
                            child: IgnorePointer(
                              child: Stack(
                                children: [
                                  AnimatedPositioned(
                                    duration: const Duration(milliseconds: 90),
                                    curve: Curves.easeOutCubic,
                                    left: (_lensPos + 0.5) * itemW -
                                        (itemW - 6) / 2,
                                    top: 5,
                                    bottom: 5,
                                    width: itemW - 6,
                                    child: AnimatedOpacity(
                                      duration:
                                          const Duration(milliseconds: 180),
                                      opacity: _active ? 1 : 0,
                                      child: AnimatedScale(
                                        duration:
                                            const Duration(milliseconds: 220),
                                        curve: Curves.easeOutBack,
                                        scale: _active ? 1.12 : 0.8,
                                        child: Container(
                                          decoration: BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(24),
                                            gradient: RadialGradient(
                                              center:
                                                  const Alignment(-0.45, -0.65),
                                              radius: 1.15,
                                              colors: [
                                                Colors.white.withValues(
                                                  alpha: style == 'liquid'
                                                      ? 0.85
                                                      : 0.55,
                                                ),
                                                Colors.white
                                                    .withValues(alpha: 0.22),
                                                const Color(
                                                  kRed,
                                                ).withValues(alpha: 0.12),
                                              ],
                                            ),
                                            border: Border.all(
                                              color: Colors.white.withValues(
                                                alpha: 0.9,
                                              ),
                                              width: 1.2,
                                            ),
                                            boxShadow: const [
                                              BoxShadow(
                                                color: Colors.black26,
                                                blurRadius: 12,
                                                offset: Offset(0, 4),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Row(
                                    children: [
                                      for (var n = 0; n < 5; n++)
                                        Expanded(
                                            child: _item(context, n, style)),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _item(BuildContext context, int n, String style) {
    final dist = (_lensPos - n).abs();
    final lens = style == 'liquid' && _active;
    final sel = _active ? n == _lensIndex : n == widget.index;
    final scale = lens ? 1 + 0.55 * math.exp(-dist * dist * 1.7) : 1.0;
    // 未选中加深对比（玻璃底上 onSurfaceVariant 太淡看不清），选中红
    final color = sel
        ? const Color(kRed)
        : (Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFFE8ECF1)
            : const Color(0xFF2F3640));
    return TweenAnimationBuilder<double>(
      tween: Tween(end: scale),
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      builder: (_, sc, child) => Transform.translate(
        offset: Offset(0, -(sc - 1) * 14),
        child: Transform.scale(scale: sc, child: child),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ValueListenableBuilder<int>(
            valueListenable: unread,
            builder: (_, v, __) => Badge(
              isLabelVisible: n == 3 && v > 0,
              label: Text(v > 99 ? '99+' : '$v'),
              child:
                  Icon(sel ? _iconsOn[n] : _icons[n], size: 23, color: color),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            _labels[n],
            style: TextStyle(
              fontSize: 11,
              fontWeight: sel ? FontWeight.w700 : FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- 首页 ----------
const _channels = [
  ('hot', '热榜', ''),
  ('recommend', '推荐', ''),
  ('nba', 'NBA', 'nba'),
  ('fifa', '国际足球', 'fifa'),
  ('lol', '英雄联盟', 'lol'),
  ('cba', 'CBA', 'cba'),
  ('csl', '中国足球', 'csl'),
  ('gambia', '步行街', ''),
  ('kog', '王者荣耀', 'kog'),
  ('val', '无畏契约', 'val'),
  ('pubg', '绝地求生', 'pubg'),
  ('digital', '数码', 'digital'),
  ('games', '游戏', 'games'),
  ('epl', '英超', 'epl'),
  ('chlg', '欧冠', 'chlg'),
  ('ai', 'AI工坊', 'ai'),
];
const _defaultChannelIds = [
  'hot',
  'recommend',
  'nba',
  'fifa',
  'lol',
  'cba',
  'csl',
  'gambia',
  'kog',
  'val',
  'pubg',
  'digital',
  'games',
];
const _coreChannelIds = {'hot', 'recommend', 'nba'};

/// 频道顺序/显隐（本地保存，频道管理页维护）
List<(String, String, String)> visibleChannels() {
  final order = List<String>.from(Store.data['channelOrder'] ?? []);
  final hidden = List<String>.from(Store.data['channelHidden'] ?? []);
  final byId = {for (final c in _channels) c.$1: c};
  final ids = <String>[];
  for (final id in order) {
    if (byId.containsKey(id) && !ids.contains(id)) ids.add(id);
  }
  for (final id in _defaultChannelIds) {
    if (!ids.contains(id)) ids.add(id);
  }
  // 可选频道默认隐藏，除非已在 order 中且未隐藏
  final result = ids
      .where(
        (id) =>
            !hidden.contains(id) &&
            (_defaultChannelIds.contains(id) || order.contains(id)),
      )
      .map((id) => byId[id]!)
      .toList();
  return result.isEmpty
      ? _defaultChannelIds.map((id) => byId[id]!).toList()
      : result;
}

const _channelTag = {
  'nba': 'nba',
  'cba': 'cba',
  'fifa': 'epl',
  'epl': 'epl',
  'chlg': 'chlg',
  'lol': 'lol',
  'kog': 'kog',
  'val': 'val',
  'pubg': 'pubg',
};

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _ch = 2; // 默认 NBA
  List<(String, String, String)> get _chs => visibleChannels();
  List<Post> _posts = [];
  List<MatchItem> _matches = [];
  String _matchDay = '';

  /// 当天有比赛显示当天，没有显示下一个比赛日（接口从两周前排起，
  /// 直接取前 12 场全是已结束旧比赛）。
  (String, List<MatchItem>) _pickMatchDay(
    List<(String, List<MatchItem>)> days,
  ) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    for (final (label, matches) in days) {
      final d = DateTime.tryParse(matches.first.date);
      if (d == null) continue;
      final day = DateTime(d.year, d.month, d.day);
      if (!day.isBefore(today)) return (label, matches);
    }
    return days.isEmpty ? ('', const []) : days.last;
  }

  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _preCount = 0;
  Object? _error;
  int _gen = 0;
  final _scroll = ScrollController();
  bool _atTop = true; // 赛程栏只在最顶端出现，与底栏显隐解耦
  Timer? _liveTimer;

  @override
  void dispose() {
    _liveTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final idx = _chs.indexWhere((c) => c.$1 == 'nba');
    if (idx >= 0) _ch = idx;
    _liveTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
      if (!_matches.any((m) => m.live)) return;
      final (id, _, _) = _chs[_ch.clamp(0, _chs.length - 1)];
      final mt = _channelTag[id];
      if (mt == null) return;
      try {
        final days = await HupuApi.schedule(mt);
        if (mounted) {
          final (label, matches) = _pickMatchDay(days);
          setState(() {
            _matchDay = label;
            _matches = matches;
          });
        }
      } catch (_) {}
    });
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      // 根源修复：赛程栏此前绑 bottomBarVisible，停滑 800ms 定时器
      // 恢复底栏时赛程栏跟着弹出。现只认滚动位置：回到最顶端才出现，
      // 上滑/停下都不弹出。
      final atTop = _scroll.offset <= 4;
      if (atTop != _atTop && mounted) {
        setState(() {
          _atTop = atTop;
        });
      }
    });
    _load();
  }

  void _switchChannel(int n) {
    if (n < 0 || n >= _chs.length || n == _ch) return;
    setState(() => _ch = n);
    _load();
  }

  Future<List<Post>> _fetchPage(String id, String tag, int preCount) async {
    switch (id) {
      case 'hot':
        // 热榜 SSR 恒 30 条无分页，旧实现分页混入 NBA 资讯冒充热榜
        return preCount == 0 ? HupuApi.hot() : Future.value(<Post>[]);
      case 'recommend':
        if (preCount == 0) return HupuApi.homeFeed();
        // 根源：newsList 无 'recommend' tagCode，实测恒返回空数组，
        // _hasMore 随即变 false 显示「没有更多了」。推荐分页改由各
        // 频道资讯按 preCount 交错合并（每频道实测分页正常），
        // 去重在 _loadMore 统一处理，可持续上滑加载。
        final pages = await Future.wait([
          for (final t in ['nba', 'fifa', 'lol', 'cba', 'kog', 'digital'])
            HupuApi.news(t, preCount: preCount).catchError((_) => <Post>[]),
        ]);
        final out = <Post>[];
        for (var i = 0; i < 8; i++) {
          for (final page in pages) {
            if (i < page.length) out.add(page[i]);
          }
        }
        return out;
      case 'gambia':
        // 根源：步行街接口分页认 page，cursor 参数被忽略恒返回第一页，
        // 去重后无新帖表现为上滑无反应。preCount 每页 +20、每页 10 条。
        final (posts, _) = await HupuApi.walkingStreet(
          page: preCount ~/ 10 + 1,
        );
        return posts;
      default:
        return HupuApi.news(tag, preCount: preCount);
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    final gen = _gen;
    final (id, _, tag) = _chs[_ch.clamp(0, _chs.length - 1)];
    try {
      final next = _preCount + 20;
      final more = await _fetchPage(id, tag, next);
      if (!mounted || gen != _gen) return;
      final seen = _posts.map((e) => e.tid).toSet();
      final fresh = more.where((e) => seen.add(e.tid)).toList();
      setState(() {
        _posts = [..._posts, ...fresh];
        _preCount = next;
        // 无新帖即停：部分频道 preCount 被接口忽略恒返回同页，
        // 只看条数会永远「上滑加载更多」且反复请求
        _hasMore = fresh.isNotEmpty && more.length >= 6;
        _loadingMore = false;
      });
      for (final post in fresh.take(10)) {
        if (post.img.isNotEmpty) {
          precacheImage(NetImageProvider(post.img), context).catchError((_) {});
        }
      }
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _load() async {
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _error = null;
      _preCount = 0;
      _hasMore = true;
    });
    final (id, _, tag) = _chs[_ch.clamp(0, _chs.length - 1)];
    try {
      final posts = await _fetchPage(id, tag, 0);
      var matches = <MatchItem>[];
      var matchDay = '';
      final mt = _channelTag[id];
      if (mt != null) {
        try {
          final days = await HupuApi.schedule(mt);
          (matchDay, matches) = _pickMatchDay(days);
        } catch (_) {}
      }
      if (!mounted || gen != _gen) return;
      // 图片预加载
      for (final p in posts.take(10)) {
        if (p.img.isNotEmpty) {
          precacheImage(NetImageProvider(p.img), context).catchError((_) {});
        }
      }
      setState(() {
        _posts = posts;
        _matches = matches;
        _matchDay = matchDay;
        _loading = false;
      });
    } catch (e) {
      if (mounted && gen == _gen) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: topBar(
        context,
        '首页',
        actions: [
          IconButton(
            icon: const Icon(Icons.leaderboard_outlined),
            tooltip: '联赛榜单',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const StandingsPage()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.menu),
            tooltip: '频道管理',
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ChannelManagePage()),
              );
              if (!mounted) return;
              final idx = _chs.indexWhere((c) => c.$1 == 'nba');
              setState(() => _ch = _ch.clamp(0, _chs.length - 1));
              if (idx >= 0 && _posts.isEmpty) _ch = idx;
              _load();
            },
          ),
          IconButton(
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SearchPage()),
            ),
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      // 回顶统一双击顶栏（全端），不再设红色回顶 FAB。
      body: Column(
        children: [
          officialTabs(
            labels: _chs.map((c) => c.$2).toList(),
            selected: _ch.clamp(0, _chs.length - 1),
            onDoubleTapSelected: _load,
            onTap: _switchChannel,
          ),
          if (_matches.isNotEmpty)
            // 赛程栏只在列表最顶端出现，上滑隐藏、停下不弹出
            Builder(
              builder: (_) => AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                height: _atTop ? 104 : 0,
                clipBehavior: Clip.hardEdge,
                decoration: BoxDecoration(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? const Color(0xFF050505)
                      : Colors.white,
                ),
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  maxHeight: 104,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 2),
                    child: SizedBox(
                      height: 96,
                      child: Row(
                        children: [
                          // 左侧赛程按钮：点进全部赛程
                          InkWell(
                            onTap: () {
                              final (id, name, _) =
                                  _chs[_ch.clamp(0, _chs.length - 1)];
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => SchedulePage(
                                    _channelTag[id] ?? 'nba',
                                    title: '$name赛程',
                                  ),
                                ),
                              );
                            },
                            child: SizedBox(
                              width: 58,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(
                                    Icons.calendar_month_outlined,
                                    color: Color(kRed),
                                    size: 22,
                                  ),
                                  const SizedBox(height: 2),
                                  const Text(
                                    '赛程',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: Color(kRed),
                                    ),
                                  ),
                                  if (_matchDay.isNotEmpty)
                                    Text(
                                      _matchDay.split(' ').first,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: const TextStyle(
                                        fontSize: 10,
                                        color: Color(0xFF868D96),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          Container(
                            width: 0.5,
                            margin: const EdgeInsets.symmetric(vertical: 10),
                            color: const Color(0xFFE9EAED),
                          ),
                          Expanded(
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              physics: const BouncingScrollPhysics(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              itemCount: _matches.length,
                              itemBuilder: (_, n) =>
                                  MatchCard(_matches[n], compact: true),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Expanded(
            child: TabSwipe(
              onPrev: () => _switchChannel(_ch - 1),
              onNext: () => _switchChannel(_ch + 1),
              child: _loading
                  ? skeletonList()
                  : _error != null
                      ? errorRetry(_error!, _load)
                      : _posts.isEmpty
                          ? errorRetry('该频道暂无内容', _load)
                          : RefreshIndicator(
                              onRefresh: _load,
                              color: const Color(kRed),
                              child: NotificationListener<ScrollNotification>(
                                onNotification: (n) {
                                  if (n.metrics.pixels >
                                      n.metrics.maxScrollExtent - 1400) {
                                    _loadMore();
                                  }
                                  return false;
                                },
                                child: postFeed(
                                  _posts,
                                  controller: _scroll,
                                  footer: Padding(
                                    padding: const EdgeInsets.all(20),
                                    child: Center(
                                      child: _loadingMore
                                          ? const CircularProgressIndicator()
                                          : Text(_hasMore ? '上滑加载更多' : '没有更多了'),
                                    ),
                                  ),
                                ),
                              ),
                            ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 全部赛程（赛程条左侧按钮点进，按日期分组）
class SchedulePage extends StatefulWidget {
  final String tag;
  final String title;
  const SchedulePage(this.tag, {super.key, this.title = '全部赛程'});
  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends State<SchedulePage> {
  List<(String, List<MatchItem>)> _days = [];
  bool _loading = true;
  Object? _error;
  final _scroll = ScrollController();
  final _targetKey = GlobalKey();
  int _targetDay = 0;
  bool _located = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // 下拉刷新时保留现有列表与滚动位置，不闪骨架屏、不丢定位
    if (_days.isEmpty) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final days = await HupuApi.schedule(widget.tag);
      if (!mounted) return;
      // 全部赛程按时间顺序排（过去→未来），打开时定位到当天，
      // 当天没比赛定位下一个比赛日；上滑可看以前、下滑看以后。
      // 旧版把过去比赛轮转到列表最底部，要滑过全部未来比赛才看得到，
      // 等于看不了以前的比赛。
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      var target = days.indexWhere((d) {
        final t = d.$2.first.startTime;
        if (t == null) return false;
        return !DateTime(t.year, t.month, t.day).isBefore(today);
      });
      if (target < 0) target = days.isEmpty ? 0 : days.length - 1;
      setState(() {
        _days = days;
        _targetDay = target;
        _loading = false;
      });
      if (!_located) {
        _located = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _jumpToTarget(animate: false);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_days.isEmpty) _error = e;
          _loading = false;
        });
      }
    }
  }

  void _jumpToTarget({bool animate = true}) {
    final ctx = _targetKey.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0,
      duration: animate ? const Duration(milliseconds: 350) : Duration.zero,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(
          context,
          widget.title,
          actions: [
            if (!_loading && _days.isNotEmpty)
              TextButton(
                onPressed: () => _jumpToTarget(),
                child: const Text('今天'),
              ),
          ],
        ),
        body: _loading
            ? skeletonList()
            : _error != null
                ? errorRetry(_error!, _load)
                : RefreshIndicator(
                    onRefresh: _load,
                    color: const Color(kRed),
                    // 全部行一次建好，定位锚点才找得到（builder 懒加载时
                    // 屏幕外的当天分组根本没建，无法 ensureVisible）。
                    child: SingleChildScrollView(
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: const EdgeInsets.only(bottom: 40),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_days.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(32),
                              child: Center(child: Text('暂无赛程')),
                            ),
                          for (var n = 0; n < _days.length; n++) ...[
                            KeyedSubtree(
                              key: n == _targetDay ? _targetKey : null,
                              child: sectionTitle(_days[n].$1),
                            ),
                            ..._days[n].$2.map((m) => MatchCard(m)),
                          ],
                        ],
                      ),
                    ),
                  ),
      ),
    );
  }
}

class MatchCard extends StatelessWidget {
  final MatchItem match;
  final bool compact;
  const MatchCard(this.match, {super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final sides = match.sides.take(2).toList();
    final scores =
        sides.map((e) => int.tryParse(e['score'] ?? '') ?? -1).toList();
    bool isWin(int idx) =>
        scores.length == 2 && scores[idx] > scores[1 - idx] && scores[idx] >= 0;

    // 小卡布局重做：定宽定高、队名弹性省略、比分定宽右对齐、头部单行省略，
    // 任何队名/赛事名长度都不会溢出（根源修复，不再微调字号）。
    if (compact) {
      return Card(
        margin: const EdgeInsets.fromLTRB(4, 0, 4, 6),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => MatchPage(match)),
          ),
          child: SizedBox(
            width: 192,
            height: 88,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 8, 11, 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 15,
                    child: Row(
                      children: [
                        if (match.live) ...[
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: Color(kRed),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                        ],
                        Expanded(
                          child: Text(
                            () {
                              final t = match.startTime;
                              if (t == null) {
                                return '${match.competition} · ${match.statusDesc}';
                              }
                              const wk = [
                                '周一',
                                '周二',
                                '周三',
                                '周四',
                                '周五',
                                '周六',
                                '周日'
                              ];
                              String two(int v) => v.toString().padLeft(2, '0');
                              final hasTime = match.startTimeStamp > 0 ||
                                  t.hour != 0 ||
                                  t.minute != 0;
                              return '${t.month}月${t.day}日 ${wk[t.weekday - 1]}'
                                  '${hasTime ? ' ${two(t.hour)}:${two(t.minute)}' : ''}';
                            }(),
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.15,
                              fontWeight: FontWeight.w600,
                              color: match.live
                                  ? const Color(kRed)
                                  : const Color(0xFF868D96),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          match.statusDesc,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.15,
                            fontWeight:
                                match.live ? FontWeight.w700 : FontWeight.w400,
                            color: match.live
                                ? const Color(kRed)
                                : const Color(0xFF868D96),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 5),
                  for (var idx = 0; idx < sides.length; idx++)
                    SizedBox(
                      height: 24,
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: netImg(
                              sides[idx]['logo']!,
                              w: 19,
                              h: 19,
                              fit: BoxFit.contain,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              sides[idx]['name']!,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.15,
                                fontWeight: isWin(idx)
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          SizedBox(
                            width: 38,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                (sides[idx]['score'] ?? '').isEmpty
                                    ? '–'
                                    : sides[idx]['score']!,
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: 15,
                                  height: 1.15,
                                  fontWeight: FontWeight.w800,
                                  color: isWin(idx)
                                      ? const Color(kRed)
                                      : (Theme.of(context).brightness ==
                                              Brightness.dark
                                          ? const Color(0xFFC9CDD3)
                                          : const Color(0xFF4A5058)),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget sideRow(int idx) {
      final side = sides[idx];
      final win = isWin(idx);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2.5),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: netImg(side['logo']!, w: 22, h: 22, fit: BoxFit.contain),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                side['name']!,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: win ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            if ((side['seriesScore'] ?? '').isNotEmpty &&
                side['seriesScore'] != '0')
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  '系列赛 ${side['seriesScore']}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF868D96),
                  ),
                ),
              ),
            Text(
              side['score']!,
              maxLines: 1,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                // 白卡上胜方红、负方深灰，两队都可读（深色卡负方浅灰）
                color: win
                    ? const Color(kRed)
                    : (Theme.of(context).brightness == Brightness.dark
                        ? const Color(0xFFC9CDD3)
                        : const Color(0xFF4A5058)),
              ),
            ),
          ],
        ),
      );
    }

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => MatchPage(match)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (match.live) ...[
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: Color(kRed),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                  ],
                  Expanded(
                    child: Text(
                      '${match.competition} · ${match.statusDesc}${match.date.isNotEmpty ? ' · ${match.date}' : ''}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight:
                            match.live ? FontWeight.w700 : FontWeight.w400,
                        color: match.live
                            ? const Color(kRed)
                            : const Color(0xFF868D96),
                      ),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right,
                    size: 16,
                    color: Color(0xFFC3C7CE),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              for (var idx = 0; idx < sides.length; idx++) sideRow(idx),
              if (match.scoreCountText.isNotEmpty || match.topName.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      if (match.scoreCountText.isNotEmpty)
                        Text(
                          match.scoreCountText,
                          maxLines: 1,
                          softWrap: false,
                          style: const TextStyle(
                            fontSize: 12,
                            height: 1.2,
                            color: Color(0xFF868D96),
                          ),
                        ),
                      if (match.scoreCountText.isNotEmpty &&
                          match.topName.isNotEmpty)
                        const SizedBox(width: 10),
                      if (match.topName.isNotEmpty)
                        Expanded(
                          child: Text(
                            '★ ${match.topName} ${match.topNum}',
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.2,
                              color: Color(kRed),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------- 发现 ----------
class DiscoverPage extends StatefulWidget {
  const DiscoverPage({super.key});
  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  List<(String, List<Zone>)> _cats = [];
  bool _loading = true;
  Object? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final cats = await HupuApi.zones();
      if (mounted) {
        setState(() {
          _cats = cats;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final followed =
        (Store.data['followedZones'] as List? ?? []).map((e) => m(e)).toList();
    return Scaffold(
      appBar: topBar(
        context,
        '发现',
        actions: [
          IconButton(
            icon: const Icon(Icons.leaderboard_outlined),
            tooltip: '联赛榜单',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const StandingsPage()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SearchPage()),
            ),
          ),
        ],
      ),
      body: _loading
          ? skeletonList()
          : _error != null
              ? errorRetry(_error!, _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  color: const Color(kRed),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    padding: const EdgeInsets.only(bottom: 112),
                    children: [
                      sectionTitle('我的关注'),
                      if (followed.isEmpty)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.favorite_border,
                                  size: 20,
                                  color: Color(kRed),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '暂无关注专区，进入专区点「关注」后显示在这里',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: Theme.of(context).brightness ==
                                              Brightness.dark
                                          ? const Color(0xFFB9B9BE)
                                          : const Color(0xFF7C828B),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        _zoneGrid(
                          followed
                              .map(
                                (z) => Zone(
                                  i(z['id']),
                                  s(z['name']),
                                  s(z['logo']),
                                  s(z['count']),
                                ),
                              )
                              .toList(),
                        ),
                      for (final (name, zones) in _cats) ...[
                        sectionTitle(name),
                        _zoneGrid(zones),
                      ],
                    ],
                  ),
                ),
    );
  }

  Widget _zoneGrid(List<Zone> zones) => GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 320,
          mainAxisExtent: 88,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemCount: zones.length,
        itemBuilder: (_, n) {
          final z = zones[n];
          // 白卡小图标样式（图二）：白/深卡底，左侧小图标完整显示，
          // 右侧名称深字 + 帖子数灰字，不再铺满封面。
          final dark = Theme.of(context).brightness == Brightness.dark;
          return Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            child: InkWell(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => ZonePage(z)),
              ).then((_) {
                if (mounted) setState(() {});
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: netImg(z.logo, w: 52, h: 52, fit: BoxFit.contain),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            z.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color:
                                  dark ? Colors.white : const Color(0xFF191919),
                            ),
                          ),
                          if (z.count.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              z.count,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: dark
                                    ? const Color(0xFFB9B9BE)
                                    : const Color(0xFF8A9099),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
}

class ZonePage extends StatefulWidget {
  final Zone zone;
  const ZonePage(this.zone, {super.key});
  @override
  State<ZonePage> createState() => _ZonePageState();
}

class _ZonePageState extends State<ZonePage> {
  static const _tabs = ['最新回复', '最新发布', '24小时榜', '精华'];
  int _tab = 0;
  Map<String, String> _info = {};
  List<Post> _posts = [];
  bool _loading = true;
  bool _loadingMore = false;
  String _cursor = '';
  Object? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _cursor.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final (_, posts, cursor) = await HupuApi.zonePosts(
        widget.zone.topicId,
        cursor: _cursor,
        sort: _tab == 1
            ? 'post'
            : _tab == 2
                ? 'hot'
                : 'reply',
      );
      if (!mounted) return;
      final seen = _posts.map((e) => e.tid).toSet();
      setState(() {
        _posts = [..._posts, ...posts.where((e) => seen.add(e.tid))];
        _cursor = cursor;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final (info, posts, cursor) = await HupuApi.zonePosts(
        widget.zone.topicId,
        sort: _tab == 1
            ? 'post'
            : _tab == 2
                ? 'hot'
                : 'reply',
      );
      if (mounted) {
        setState(() {
          if (info.isNotEmpty) _info = info;
          _posts = posts;
          _cursor = cursor;
          _loading = false;
        });
        // 精华筛完为空自动往后翻（最多 3 页）
        var guard = 0;
        while (_tab == 3 &&
            _posts.where((x) => x.recommend >= 20).isEmpty &&
            _cursor.isNotEmpty &&
            guard++ < 3) {
          await _loadMore();
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  bool get _followed => (Store.data['followedZones'] as List? ?? []).any(
        (e) => i(m(e)['id']) == widget.zone.topicId,
      );

  void _toggleFollow() {
    final list = List.of(Store.data['followedZones'] as List? ?? []);
    if (_followed) {
      list.removeWhere((e) => i(m(e)['id']) == widget.zone.topicId);
    } else {
      list.add({
        'id': widget.zone.topicId,
        'name': widget.zone.name,
        'logo': widget.zone.logo,
        'count': widget.zone.count,
      });
    }
    Store.data['followedZones'] = list;
    Store.save();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(context, _info['name'] ?? widget.zone.name),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: const Color(kRed),
          foregroundColor: Colors.white,
          icon: const Icon(Icons.edit_outlined),
          label: const Text('发帖'),
          onPressed: () async {
            final tid = await Navigator.push<String>(
              context,
              MaterialPageRoute(
                builder: (_) => NewPostPage(
                  topicId: widget.zone.topicId,
                  zoneName: _info['name'] ?? widget.zone.name,
                ),
              ),
            );
            if (tid != null && tid.isNotEmpty && mounted) _load();
          },
        ),
        body: _loading
            ? skeletonList()
            : _error != null
                ? errorRetry(_error!, _load)
                : RefreshIndicator(
                    onRefresh: _load,
                    color: const Color(kRed),
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (n) {
                        if (n.metrics.pixels >
                            n.metrics.maxScrollExtent - 600) {
                          _loadMore();
                        }
                        return false;
                      },
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        padding: const EdgeInsets.only(bottom: 112),
                        children: [
                          // 专区官方头部：白底通栏
                          Container(
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                    ? const Color(0xFF050505)
                                    : Colors.white,
                            margin: const EdgeInsets.only(bottom: 8),
                            child: Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 18, 16, 18),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: netImg(
                                      _info['logo'] ?? widget.zone.logo,
                                      w: 64,
                                      h: 64,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _info['name'] ?? widget.zone.name,
                                          style: const TextStyle(
                                            fontSize: 19,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        if ((_info['desc'] ?? '').isNotEmpty)
                                          Text(
                                            _info['desc']!,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFF868D96),
                                            ),
                                          ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '关注 ${_info['followed'] ?? ''} · 帖子 ${_info['threads'] ?? ''}',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            color: Color(0xFF868D96),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  FilledButton(
                                    style: FilledButton.styleFrom(
                                      elevation: 0,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 18,
                                        vertical: 8,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                      backgroundColor: _followed
                                          ? const Color(0xFFB8BCC4)
                                          : const Color(kRed),
                                    ),
                                    onPressed: _toggleFollow,
                                    child: Text(_followed ? '已关注' : '关注'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          officialTabs(
                            labels: _tabs,
                            selected: _tab,
                            expand: true,
                            onTap: (n) {
                              if (n == _tab) return;
                              setState(() {
                                _tab = n;
                                _posts = [];
                                _cursor = '';
                              });
                              _load();
                            },
                          ),
                          const SizedBox(height: 8),
                          Builder(
                            builder: (ctx) {
                              final list = _tab == 3
                                  ? _posts
                                      .where((x) => x.recommend >= 20)
                                      .toList()
                                  : _posts;
                              final cols = feedCols(
                                MediaQuery.sizeOf(ctx).width,
                              );
                              if (cols == 1) {
                                return Column(
                                  children:
                                      list.map((p) => PostCard(p)).toList(),
                                );
                              }
                              return GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 6),
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: cols,
                                  mainAxisExtent: 132 *
                                      MediaQuery.textScalerOf(context).scale(1),
                                  crossAxisSpacing: 2,
                                  mainAxisSpacing: 2,
                                ),
                                itemCount: list.length,
                                itemBuilder: (_, n) =>
                                    PostCard(list[n], fill: true),
                              );
                            },
                          ),
                          if (_tab == 3 &&
                              _posts.where((x) => x.recommend >= 20).isEmpty &&
                              !_loading)
                            const Padding(
                              padding: EdgeInsets.all(24),
                              child: Center(child: Text('暂无精华帖（推荐 ≥ 20）')),
                            ),
                          Padding(
                            padding: const EdgeInsets.all(20),
                            child: Center(
                              child: _loadingMore
                                  ? const CircularProgressIndicator()
                                  : Text(_cursor.isEmpty ? '没有更多了' : '上滑加载更多'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
      ),
    );
  }
}

// ---------- 评分 ----------
const _tags = [
  ('nba', 'NBA'),
  ('cba', 'CBA'),
  ('epl', '英超'),
  ('chlg', '欧冠'),
  ('worldcup', '世界杯'),
  ('asiacup', '男篮亚洲杯'),
  ('lol', '英雄联盟'),
  ('lpl', 'LPL'),
  ('lck', 'LCK'),
  ('kog', '王者荣耀'),
  ('pubg', '绝地求生'),
  ('tennis', '网球'),
  ('wnba', 'WNBA'),
  ('cuba', 'CUBA'),
  ('val', '无畏契约'),
  ('cs2', 'CS2'),
];

class ScorePage extends StatefulWidget {
  const ScorePage({super.key});
  @override
  State<ScorePage> createState() => _ScorePageState();
}

class _ScorePageState extends State<ScorePage> {
  int _tag = 0;
  List<(String, List<MatchItem>)> _days = [];
  bool _loading = true;
  Object? _error;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _load();
    // 直播比分 30 秒自动刷新
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_days.any((d) => d.$2.any((m) => m.live))) _load(silent: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final days = await HupuApi.schedule(_tags[_tag].$1);
      if (mounted) {
        setState(() {
          _days = days;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: topBar(
        context,
        '评分',
        actions: [
          IconButton(
            icon: const Icon(Icons.leaderboard_outlined),
            tooltip: '联赛榜单',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => StandingsPage(initialLeague: _tags[_tag].$1),
              ),
            ),
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: Column(
        children: [
          officialTabs(
            labels: _tags.map((t) => t.$2).toList(),
            selected: _tag,
            onDoubleTapSelected: _load,
            onTap: (n) {
              if (n != _tag) {
                setState(() => _tag = n);
                _load();
              }
            },
          ),
          Expanded(
            child: TabSwipe(
              onPrev: () {
                if (_tag > 0) {
                  setState(() => _tag--);
                  _load();
                }
              },
              onNext: () {
                if (_tag < _tags.length - 1) {
                  setState(() => _tag++);
                  _load();
                }
              },
              child: _loading
                  ? skeletonList()
                  : _error != null
                      ? errorRetry(_error!, _load)
                      : RefreshIndicator(
                          onRefresh: _load,
                          color: const Color(kRed),
                          child: Builder(
                            builder: (_) {
                              final rows = <Widget>[];
                              // 优先当天比赛，没有则上一个比赛日：
                              // 只留今天及以前并倒序，首组即目标比赛日。
                              final now = DateTime.now();
                              final today =
                                  DateTime(now.year, now.month, now.day);
                              final past = _days
                                  .where((d) {
                                    final t = d.$2.first.startTime;
                                    if (t == null) return false;
                                    return !DateTime(
                                      t.year,
                                      t.month,
                                      t.day,
                                    ).isAfter(today);
                                  })
                                  .toList()
                                  .reversed;
                              for (final (label, matches) in past) {
                                rows.add(sectionTitle(label));
                                rows.add(
                                  LayoutBuilder(
                                    builder: (_, c) {
                                      final cols = c.maxWidth >= 820 ? 2 : 1;
                                      if (cols == 1) {
                                        return Column(
                                          children: matches
                                              .map((m) => MatchCard(m))
                                              .toList(),
                                        );
                                      }
                                      return GridView.builder(
                                        shrinkWrap: true,
                                        physics:
                                            const NeverScrollableScrollPhysics(),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                        ),
                                        gridDelegate:
                                            SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: cols,
                                          // 卡片自然高约 138（含边距），
                                          // 旧值 124 截断底部红字并与下行重叠；
                                          // 随字体大小设置等比放大。
                                          mainAxisExtent: 146 *
                                              MediaQuery.textScalerOf(context)
                                                  .scale(1),
                                          crossAxisSpacing: 2,
                                          mainAxisSpacing: 2,
                                        ),
                                        itemCount: matches.length,
                                        itemBuilder: (_, n) =>
                                            MatchCard(matches[n]),
                                      );
                                    },
                                  ),
                                );
                              }
                              if (rows.isEmpty) {
                                rows.add(
                                  const Padding(
                                    padding: EdgeInsets.all(32),
                                    child: Center(child: Text('暂无赛程')),
                                  ),
                                );
                              }
                              return ListView.builder(
                                cacheExtent: 800,
                                physics: const AlwaysScrollableScrollPhysics(
                                  parent: BouncingScrollPhysics(),
                                ),
                                padding: const EdgeInsets.only(bottom: 112),
                                itemCount: rows.length,
                                itemBuilder: (_, n) => rows[n],
                              );
                            },
                          ),
                        ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- 比赛详情 / 评分条目 / 球员 ----------
Widget sectionTitle(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Row(
        children: [
          Container(
            width: 3.5,
            height: 16,
            decoration: BoxDecoration(
              color: const Color(kRed),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

Widget dataTable(
  List<String> headers,
  List<List<String>> rows, {
  void Function(int)? onRowTap,
  double firstWidth = 92,
}) {
  if (headers.isEmpty || rows.isEmpty) {
    return const Padding(
      padding: EdgeInsets.all(20),
      child: Center(child: Text('暂无数据')),
    );
  }
  return Card(
    child: Builder(
      builder: (context) {
        final dark = Theme.of(context).brightness == Brightness.dark;
        return LayoutBuilder(
          builder: (_, c) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: c.maxWidth),
              child: DataTable(
                showCheckboxColumn: false,
                headingRowHeight: 34,
                dataRowMinHeight: 36,
                dataRowMaxHeight: 42,
                columnSpacing: 16,
                horizontalMargin: 14,
                dividerThickness: 0.5,
                headingRowColor: WidgetStateProperty.all(
                  dark ? const Color(0xFF17171A) : const Color(0xFFF4F5F7),
                ),
                columns: [
                  for (final h in headers)
                    DataColumn(
                      label: Text(
                        h,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
                rows: [
                  for (var r = 0; r < rows.length; r++)
                    DataRow(
                      color: WidgetStateProperty.all(
                        r.isOdd
                            ? (dark
                                ? const Color(0xFF232326)
                                : const Color(0xFFFAFAFB))
                            : (dark ? const Color(0xFF0D0D0F) : Colors.white),
                      ),
                      onSelectChanged:
                          onRowTap == null ? null : (_) => onRowTap(r),
                      cells: [
                        for (var c = 0; c < headers.length; c++)
                          DataCell(
                            SizedBox(
                              width: c == 0 ? firstWidth : null,
                              child: Text(
                                c < rows[r].length ? rows[r][c] : '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: c == 0 || headers[c] == '得分'
                                      ? FontWeight.w700
                                      : FontWeight.normal,
                                  color: headers[c] == '得分'
                                      ? const Color(kRed)
                                      : null,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}


/// 官方统计球衣号图标轮廓（首发橙/替补浅蓝灰）
class _JerseyClipper extends CustomClipper<Path> {
  const _JerseyClipper();
  @override
  Path getClip(Size size) {
    final w = size.width, h = size.height;
    return Path()
      ..moveTo(w * 0.28, 0)
      ..quadraticBezierTo(w * 0.5, h * 0.28, w * 0.72, 0)
      ..lineTo(w, h * 0.18)
      ..lineTo(w * 0.86, h * 0.42)
      ..lineTo(w * 0.86, h)
      ..lineTo(w * 0.14, h)
      ..lineTo(w * 0.14, h * 0.42)
      ..lineTo(0, h * 0.18)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class MatchPage extends StatefulWidget {
  final MatchItem match;
  const MatchPage(this.match, {super.key});
  @override
  State<MatchPage> createState() => _MatchPageState();
}

class _MatchPageState extends State<MatchPage> {
  Map<String, dynamic> _d = {};
  List<Post> _discuss = [];
  bool _loading = true;
  Object? _error;
  int _tab = 0;
  int _scoreTeam = 0;
  int _boSel = 0;
  String _awayRank = '';
  String _homeRank = '';
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.match.live) {
      _timer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => _load(silent: true),
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final d = await HupuApi.matchDetail(widget.match);
      if (!mounted) return;
      setState(() {
        _d = d;
        _loading = false;
        if (s(d['awayRank']).isNotEmpty) _awayRank = s(d['awayRank']);
        if (s(d['homeRank']).isNotEmpty) _homeRank = s(d['homeRank']);
      });
      // 官方比分牌队名下客/主排名：matchInfo 排名常为空，球队页 header 补齐
      if (widget.match.isBasketball &&
          (_awayRank.isEmpty || _homeRank.isEmpty)) {
        Future<String> rankOf(String name) async {
          try {
            final r = ExtraApi.resolveTeam(
              name,
              widget.match.league.toLowerCase(),
            );
            if (r == null) return '';
            final e = await ExtraApi.teamEntry(r.$1, r.$2);
            final h = m(e['header']);
            final rank = s(h['rank']);
            if (rank.isEmpty || rank == '0') return '';
            final area = s(h['area']).toUpperCase();
            if (area == 'E') return '东部第$rank';
            if (area == 'W') return '西部第$rank';
            return '第$rank';
          } catch (_) {
            return '';
          }
        }

        final ranks = await Future.wait([
          _awayRank.isEmpty ? rankOf(s(d['awayName'])) : Future.value(''),
          _homeRank.isEmpty ? rankOf(s(d['homeName'])) : Future.value(''),
        ]);
        if (mounted) {
          setState(() {
            if (ranks[0].isNotEmpty) _awayRank = ranks[0];
            if (ranks[1].isNotEmpty) _homeRank = ranks[1];
          });
        }
      }
      if (_discuss.isEmpty) {
        try {
          final q = '${s(d['awayName'])} ${s(d['homeName'])}';
          final posts = await HupuApi.search(q);
          if (mounted) setState(() => _discuss = posts);
        } catch (_) {}
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  List<Map<String, String>> _maps(dynamic v) =>
      l(v).map((e) => m(e).map((k, val) => MapEntry(k, s(val)))).toList();

  void _openScoreItem(Map<String, String> item) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScoreItemPage(
          item,
          league: widget.match.league,
          isBasketball: widget.match.isBasketball,
        ),
      ),
    );
  }

  /// 官方能点进的都可点：阵容/BoxScore 球员 -> 评分条目或球员页
  void _openPlayer(String name, String playerId, String logo) {
    for (final it in _maps(m(_d['board'])['items'])) {
      if ((playerId.isNotEmpty && it['itemId'] == playerId) ||
          it['name'] == name) {
        _openScoreItem(it);
        return;
      }
    }
    if (playerId.isNotEmpty) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PlayerPage(
            playerId,
            name: name,
            league: widget.match.league,
            logo: logo,
          ),
        ),
      );
    }
  }

  void _openTeam(String name, String logo) {
    if (name.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TeamPage(name, logo: logo, league: widget.match.league),
      ),
    );
  }

  Color _hex(String hex, Color fallback) {
    final h = hex.replaceAll('#', '').trim();
    if (h.length == 6) {
      final v = int.tryParse(h, radix: 16);
      if (v != null) return Color(0xFF000000 | v);
    }
    return fallback;
  }

  /// 虎扑评分页（官方 App 一比一）：球队切换条 + 大头像球员卡，
  /// 右侧大五星、蓝色大评分、JRs 评分人数，底部热门评论引用条。
  Widget _scoreList() {
    final board = m(_d['board']);
    final items = _maps(board['items']);
    var groups = _maps(board['groups'])
        .where((g) => items.any((it) => it['teamId'] == g['teamId']))
        .toList();
    // 官方切换条客队在左、主队在右
    groups.sort((a, b) {
      int rank(Map<String, String> g) =>
          g['name'] == s(_d['awayName']) ? 0 : (g['name'] == s(_d['homeName']) ? 1 : 2);
      return rank(a).compareTo(rank(b));
    });
    if (items.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text('暂无评分数据')),
      );
    }
    String countText(String raw) {
      final n = int.tryParse(raw) ?? 0;
      if (n <= 0) return '';
      if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}万 JRs评分';
      return '${n}JRs评分';
    }

    Widget tile(Map<String, String> it) {
      return Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => _openScoreItem(it),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Builder(
              builder: (context) {
                final dark =
                    Theme.of(context).brightness == Brightness.dark;
                final scoreColor = _hex(
                  dark
                      ? (it['scoreColorNight'] ?? '')
                      : (it['scoreColorDay'] ?? ''),
                  dark ? const Color(0xFF53D0FE) : const Color(0xFF28A4ED),
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: netImg(it['logo'] ?? '',
                              w: 62, h: 87, fit: BoxFit.cover),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                it['name'] ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if ((it['stats'] ?? '').isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  it['stats']!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: Color(0xFF8A9099),
                                  ),
                                ),
                              ],
                              if ((it['label'] ?? '').isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: _hex(
                                      dark
                                          ? (it['labelBgNight'] ?? '')
                                          : (it['labelBgDay'] ?? ''),
                                      const Color(kRed)
                                          .withValues(alpha: .09),
                                    ),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                  child: Text(
                                    it['label']!,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      height: 1.25,
                                      fontWeight: FontWeight.w600,
                                      color: _hex(
                                        dark
                                            ? (it['labelTextNight'] ?? '')
                                            : (it['labelTextDay'] ?? ''),
                                        const Color(kRed),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var star = 0; star < 5; star++)
                                  Icon(
                                    Icons.star,
                                    size: 21,
                                    color: dark
                                        ? const Color(0xFF3C4046)
                                        : const Color(0xFFD8DBDF),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              it['score'] ?? '',
                              style: TextStyle(
                                fontSize: 29,
                                height: 1.1,
                                fontWeight: FontWeight.w800,
                                color: scoreColor,
                              ),
                            ),
                            if (countText(it['scoreCount'] ?? '')
                                .isNotEmpty)
                              Text(
                                countText(it['scoreCount'] ?? ''),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFF8A9099),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                    if ((it['hotComment'] ?? '').isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding:
                            const EdgeInsets.fromLTRB(10, 8, 8, 8),
                        decoration: BoxDecoration(
                          color: dark
                              ? const Color(0xFF2A2118)
                              : const Color(0xFFFFF6EC),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                it['hotComment']!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: dark
                                      ? const Color(0xFFD8A679)
                                      : const Color(0xFF9A5B33),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Icon(
                              Icons.open_in_new,
                              size: 15,
                              color: dark
                                  ? const Color(0xFFD8A679)
                                  : const Color(0xFFB07A4F),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      );
    }

    // 宽屏评分双列，窄屏单列
    Widget tiles(List<Map<String, String>> list) => LayoutBuilder(
          builder: (_, c) {
            if (c.maxWidth < 820) {
              return Column(children: list.map(tile).toList());
            }
            return Column(
              children: [
                for (var i = 0; i < list.length; i += 2)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: tile(list[i])),
                      const SizedBox(width: 4),
                      if (i + 1 < list.length)
                        Expanded(child: tile(list[i + 1]))
                      else
                        const Spacer(),
                    ],
                  ),
              ],
            );
          },
        );

    // 电竞官方评分页：全场评分对比 + 局次切换 + 两队/趣评切换
    final bos = l(board['bos'])
        .map((e) => (
              name: s(m(e)['name']),
              items: _maps(m(e)['items']),
            ))
        .where((b) => b.items.isNotEmpty)
        .toList();
    if (widget.match.isEsports && bos.isNotEmpty && groups.length >= 2) {
      final boSel = _boSel.clamp(0, bos.length - 1);
      final boItems = bos[boSel].items;
      bool isPlayer(Map<String, String> it) =>
          (it['type'] ?? '').isEmpty || it['type'] == 'player';
      // 全场聚合：同名同队跨局加权平均
      List<Map<String, String>> aggregate(String teamId) {
        final byName = <String, List<Map<String, String>>>{};
        for (final b in bos) {
          for (final it in b.items) {
            if (it['teamId'] == teamId && isPlayer(it)) {
              byName.putIfAbsent(it['name'] ?? '', () => []).add(it);
            }
          }
        }
        final out = <Map<String, String>>[];
        byName.forEach((name, list) {
          var weighted = 0.0, count = 0;
          for (final it in list) {
            final c = i(it['scoreCount']);
            weighted += (double.tryParse(it['score'] ?? '') ?? 0) * c;
            count += c;
          }
          out.add({
            ...list.first,
            'score': count == 0 ? '' : (weighted / count).toStringAsFixed(1),
            'scoreCount': '$count',
          });
        });
        out.sort((a, b) =>
            (double.tryParse(b['score'] ?? '') ?? 0)
                .compareTo(double.tryParse(a['score'] ?? '') ?? 0));
        return out;
      }

      final leftAll = aggregate(groups[0]['teamId'] ?? '');
      final rightAll = aggregate(groups[1]['teamId'] ?? '');
      final rows = leftAll.length > rightAll.length
          ? leftAll.length
          : rightAll.length;
      Widget compareCell(Map<String, String>? it, bool left) {
        if (it == null) return const Expanded(child: SizedBox());
        final score = double.tryParse(it['score'] ?? '') ?? 0;
        final color = score >= 8
            ? const Color(0xFF28A4ED)
            : (score >= 6
                ? const Color(0xFFF5A623)
                : const Color(0xFFE5484D));
        final name = Expanded(
          child: Text(
            it['name'] ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: left ? TextAlign.right : TextAlign.left,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        );
        final badge = Container(
          width: 44,
          padding: const EdgeInsets.symmetric(vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            it['score'] ?? '',
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 15, fontWeight: FontWeight.w800, color: color),
          ),
        );
        return Expanded(
          child: InkWell(
            onTap: () => _openScoreItem(it),
            child: Row(
              children: left
                  ? [name, const SizedBox(width: 8), badge]
                  : [badge, const SizedBox(width: 8), name],
            ),
          ),
        );
      }

      final switchLabels = [
        groups[0]['name'] ?? '',
        groups[1]['name'] ?? '',
        '趣评',
      ];
      final sel = _scoreTeam.clamp(0, switchLabels.length - 1);
      final shown = sel == 2
          ? boItems.where((it) => !isPlayer(it)).toList()
          : boItems
              .where((it) =>
                  it['teamId'] == groups[sel]['teamId'] && isPlayer(it))
              .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          sectionTitle('全场评分对比'),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Flexible(
                              child: Text(groups[0]['name'] ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700)),
                            ),
                            const SizedBox(width: 6),
                            netImg(groups[0]['logo'] ?? '',
                                w: 26, h: 26, fit: BoxFit.contain),
                          ],
                        ),
                      ),
                      const SizedBox(
                        width: 44,
                        child: Text('VS',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 12, color: Color(0xFF8A9099))),
                      ),
                      Expanded(
                        child: Row(
                          children: [
                            netImg(groups[1]['logo'] ?? '',
                                w: 26, h: 26, fit: BoxFit.contain),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(groups[1]['name'] ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  for (var r = 0; r < rows; r++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          compareCell(
                              r < leftAll.length ? leftAll[r] : null, true),
                          const SizedBox(
                            width: 44,
                            child: Icon(Icons.sports_esports,
                                size: 17, color: Color(0xFFB7BCC4)),
                          ),
                          compareCell(
                              r < rightAll.length ? rightAll[r] : null, false),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          // 局次切换（官方：第N局横排，选中红字下划线）
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 2),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var n = 0; n < bos.length; n++)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _boSel = n),
                      child: Container(
                        margin: const EdgeInsets.only(right: 22),
                        padding: const EdgeInsets.only(bottom: 6),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              width: 2.5,
                              color: n == boSel
                                  ? const Color(kRed)
                                  : Colors.transparent,
                            ),
                          ),
                        ),
                        child: Text(
                          bos[n].name,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: n == boSel
                                ? FontWeight.w700
                                : FontWeight.w400,
                            color: n == boSel
                                ? const Color(kRed)
                                : const Color(0xFF8A9099),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          // 两队 / 趣评切换条
          Builder(
            builder: (context) {
              final dark = Theme.of(context).brightness == Brightness.dark;
              return Container(
                margin: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: dark
                      ? const Color(0xFF17171A)
                      : const Color(0xFFF2F3F5),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(
                  children: [
                    for (var n = 0; n < switchLabels.length; n++)
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _scoreTeam = n),
                          child: Container(
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: n == sel
                                  ? (dark
                                      ? const Color(0xFF26262B)
                                      : Colors.white)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (n < 2) ...[
                                  netImg(groups[n]['logo'] ?? '',
                                      w: 24, h: 24, fit: BoxFit.contain),
                                  const SizedBox(width: 6),
                                ],
                                Flexible(
                                  child: Text(
                                    switchLabels[n],
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: n == sel
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                      color: n == sel
                                          ? (dark
                                              ? Colors.white
                                              : const Color(0xFF111318))
                                          : const Color(0xFF8A9099),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          if (shown.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('暂无评分数据')),
            )
          else
            tiles(shown),
        ],
      );
    }

    if (groups.length < 2) return tiles(items);
    final sel = _scoreTeam.clamp(0, groups.length - 1);
    final teamItems =
        items.where((it) => it['teamId'] == groups[sel]['teamId']).toList();
    final used = items
        .where((it) => groups.any((g) => g['teamId'] == it['teamId']))
        .map((it) => it['bizNo'])
        .toSet();
    final rest = items.where((it) => !used.contains(it['bizNo'])).toList();
    return Column(
      children: [
        // 官方球队切换条：灰底，选中白底黑字，未选中灰字
        Builder(
          builder: (context) {
            final dark = Theme.of(context).brightness == Brightness.dark;
            return Container(
              margin: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: dark
                    ? const Color(0xFF17171A)
                    : const Color(0xFFF2F3F5),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Row(
                children: [
                  for (var n = 0; n < groups.length; n++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _scoreTeam = n),
                        child: Container(
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: n == sel
                                ? (dark
                                    ? const Color(0xFF26262B)
                                    : Colors.white)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              netImg(groups[n]['logo'] ?? '',
                                  w: 24, h: 24, fit: BoxFit.contain),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  groups[n]['name'] ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: n == sel
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                    color: n == sel
                                        ? (dark
                                            ? Colors.white
                                            : const Color(0xFF111318))
                                        : const Color(0xFF8A9099),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        tiles(teamItems),
        if (rest.isNotEmpty) ...[
          sectionTitle('其他'),
          tiles(rest),
        ],
      ],
    );
  }

  /// 比赛技术统计（官方 App 写法）：姓氏短名（alias）不截断、名字前不加
  /// “首发”二字；前五首发橙色球衣号、替补浅蓝灰球衣号、中间分隔线；
  /// 表头齐全可横滑；底部总计/命中率/本场未出场。
  Widget _boxTable(String title, List<Map<String, String>> box) {
    if (box.isEmpty) return const SizedBox.shrink();
    final boardItems = _maps(m(_d['board'])['items']);
    final played = box.where((x) => x['dnp'] != '1').toList();
    final dnp = box.where((x) => x['dnp'] == '1').toList();
    final starters = played.where((x) => x['starter'] == '首发').toList();
    final bench = played.where((x) => x['starter'] != '首发').toList();
    final ordered = [...starters, ...bench];
    String shortName(Map<String, String> x) {
      final alias = (x['alias'] ?? '').trim();
      if (alias.isNotEmpty) return alias;
      final name = x['name'] ?? '';
      final parts = name.split(RegExp(r'[-·]'));
      return parts.length > 1 ? parts.last : name;
    }

    int num(String? v) => int.tryParse((v ?? '').trim()) ?? 0;
    (int, int) madeAtt(String? v) {
      final parts = (v ?? '').split(RegExp(r'[-/]'));
      if (parts.length != 2) return (0, 0);
      return (num(parts[0]), num(parts[1]));
    }

    String sumKey(String k) =>
        '${ordered.fold(0, (a, x) => a + num(x[k]))}';
    String sumPair(String k) {
      var made = 0, att = 0;
      for (final x in ordered) {
        final (m1, a1) = madeAtt(x[k]);
        made += m1;
        att += a1;
      }
      return '$made-$att';
    }

    String pct(String k) {
      var made = 0, att = 0;
      for (final x in ordered) {
        final (m1, a1) = madeAtt(x[k]);
        made += m1;
        att += a1;
      }
      if (att == 0) return '-';
      return '${(made * 100 / att).toStringAsFixed(1)}%';
    }

    const headers = [
      '球员', '时间', '得分', '篮板', '助攻', '投篮', '三分', '罚球',
      '抢断', '盖帽', '失误', '犯规', '正负', '评分',
    ];
    const widths = <double>[
      124, 56, 44, 44, 44, 58, 58, 58, 44, 44, 44, 44, 48, 48,
    ];
    List<String> cells(Map<String, String> x) => [
          shortName(x),
          x['mins'] ?? '',
          x['pts'] ?? '',
          x['reb'] ?? '',
          x['ast'] ?? '',
          (x['fg'] ?? '').replaceAll('/', '-'),
          (x['tp'] ?? '').replaceAll('/', '-'),
          (x['ft'] ?? '').replaceAll('/', '-'),
          x['stl'] ?? '',
          x['blk'] ?? '',
          x['to'] ?? '',
          x['pf'] ?? '',
          x['pm'] ?? '',
          x['score'] ?? '',
        ];
    final totalCells = [
      '总计', '-', sumKey('pts'), sumKey('reb'), sumKey('ast'),
      sumPair('fg'), sumPair('tp'), sumPair('ft'), sumKey('stl'),
      sumKey('blk'), sumKey('to'), sumKey('pf'), '', '',
    ];
    final pctCells = [
      '命中率', '', '', '', '', pct('fg'), pct('tp'), pct('ft'),
      '', '', '', '', '', '',
    ];

    void openPlayer(Map<String, String> x) {
      for (final it in boardItems) {
        if (it['itemId'] == x['playerId'] || it['name'] == x['name']) {
          _openScoreItem(it);
          return;
        }
      }
      if ((x['playerId'] ?? '').isNotEmpty) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PlayerPage(
              x['playerId']!,
              name: x['name'] ?? '',
              league: widget.match.league,
              logo: x['logo'] ?? '',
            ),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        sectionTitle(title),
        Card(
          child: Builder(
            builder: (context) {
              final dark = Theme.of(context).brightness == Brightness.dark;
              final zebra = dark
                  ? const Color(0xFF17171A)
                  : const Color(0xFFF5F6F8);
              Widget jersey(String number, bool starter) => ClipPath(
                    clipper: const _JerseyClipper(),
                    child: Container(
                      width: 30,
                      height: 26,
                      alignment: Alignment.center,
                      color: starter
                          ? const Color(0xFFF08A1D)
                          : (dark
                              ? const Color(0xFF3A424E)
                              : const Color(0xFFD7DEE8)),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Text(
                          number,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1,
                            fontWeight: FontWeight.w800,
                            color: starter
                                ? Colors.white
                                : (dark
                                    ? const Color(0xFFD7DEE8)
                                    : const Color(0xFF4A5568)),
                          ),
                        ),
                      ),
                    ),
                  );
              Widget row(List<String> cs,
                  {Map<String, String>? player,
                  bool header = false,
                  bool bold = false,
                  Color? bg}) {
                return InkWell(
                  onTap: player == null ? null : () => openPlayer(player),
                  child: Container(
                    color: bg,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        for (var c = 0; c < headers.length; c++)
                          SizedBox(
                            width: widths[c],
                            height: 38,
                            child: c == 0 && player != null
                                ? Row(
                                    children: [
                                      jersey(player['number'] ?? '',
                                          player['starter'] == '首发'),
                                      const SizedBox(width: 7),
                                      Expanded(
                                        child: Text(
                                          cs[c],
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                    ],
                                  )
                                : Align(
                                    alignment: c == 0
                                        ? Alignment.centerLeft
                                        : Alignment.center,
                                    child: Text(
                                      cs[c],
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: header ? 12.5 : 13.5,
                                        fontWeight: header || bold
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                          ),
                      ],
                    ),
                  ),
                );
              }

              final tableWidth =
                  widths.fold(0.0, (a, b) => a + b) + 24;
              return LayoutBuilder(
                builder: (_, c) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: SizedBox(
                    width: tableWidth < c.maxWidth ? c.maxWidth : tableWidth,
                    child: Column(
                      children: [
                        row(headers, header: true),
                        for (var r = 0; r < ordered.length; r++) ...[
                          if (r == starters.length && bench.isNotEmpty)
                            Divider(
                              height: 1,
                              thickness: 0.8,
                              color: dark
                                  ? const Color(0xFF2E2E33)
                                  : const Color(0xFFD9DCE1),
                            ),
                          row(
                            cells(ordered[r]),
                            player: ordered[r],
                            bg: r.isOdd ? zebra : null,
                          ),
                        ],
                        row(totalCells, bold: true, bg: zebra),
                        row(pctCells),
                        if (dnp.isNotEmpty)
                          ExpansionTile(
                            tilePadding:
                                const EdgeInsets.symmetric(horizontal: 12),
                            title: Text(
                              '本场${dnp.length}人未出场',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF868D96),
                              ),
                            ),
                            children: [
                              for (final x in dnp)
                                InkWell(
                                  onTap: () => openPlayer(x),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        12, 4, 12, 4),
                                    child: Row(
                                      children: [
                                        jersey(x['number'] ?? '', false),
                                        const SizedBox(width: 7),
                                        Text(
                                          shortName(x),
                                          style: const TextStyle(
                                              fontSize: 13.5),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 6),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final match = widget.match;
    final quarter = m(_d['quarter']);
    final esport = match.isEsports;
    // 篮球去掉无数据的实时胜率；电竞只保留虎扑评分和讨论
    final tabs = esport
        ? ['虎扑评分', '讨论']
        : ['战报', '虎扑评分', '统计', '讨论', '直播'];
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(
          context,
          s(_d['competition']).isEmpty
              ? match.competition
              : s(_d['competition']),
        ),
        body: _loading
            ? skeletonList()
            : _error != null
                ? errorRetry(_error!, _load)
                : Column(
                    children: [
                      // 比分牌（官方 App 一比一）：两队图标在两边、比分在中间，
                      // 已结束与日期在比分中间上方，客/主排名在队名下方；
                      // 比分牌固定，左右滑只滑下方标签内容
                      Builder(
                        builder: (context) {
                          Widget side(String nameK, String logoK,
                              String rank, String tag) {
                            return Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () =>
                                    _openTeam(s(_d[nameK]), s(_d[logoK])),
                                child: Column(
                                  children: [
                                    netImg(s(_d[logoK]),
                                        w: 54, h: 54, fit: BoxFit.contain),
                                    const SizedBox(height: 6),
                                    Text(
                                      s(_d[nameK]),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      rank.isEmpty ? tag : '$tag/$rank',
                                      maxLines: 1,
                                      style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF8A919E)),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }

                          Widget scoreText(String scoreK, String otherK) {
                            final win =
                                (int.tryParse(s(_d[scoreK])) ?? 0) >
                                    (int.tryParse(s(_d[otherK])) ?? 0);
                            return Text(
                              s(_d[scoreK]).isEmpty ? '-' : s(_d[scoreK]),
                              style: TextStyle(
                                fontSize: 34,
                                height: 1.1,
                                fontWeight: FontWeight.w700,
                                color: win
                                    ? Colors.white
                                    : const Color(0xFF9AA3B2),
                              ),
                            );
                          }

                          final dt = DateTime.tryParse(s(_d['matchTime'])) ??
                              widget.match.startTime;
                          final dateText = dt == null
                              ? ''
                              : '${dt.month}月${dt.day}日';
                          final timeText = dt == null
                              ? ''
                              : '${dt.hour}:${dt.minute.toString().padLeft(2, '0')}';
                          return Container(
                            padding:
                                const EdgeInsets.fromLTRB(16, 18, 16, 16),
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Color(0xFF232838),
                                  Color(0xFF12151F),
                                  Color(0xFF0B0D14),
                                ],
                                stops: [0, 0.55, 1],
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                side('awayName', 'awayLogo', _awayRank, '客'),
                                Expanded(
                                  flex: 2,
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 14),
                                    child: Column(
                                      children: [
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            if (match.live) ...[
                                              Container(
                                                width: 7,
                                                height: 7,
                                                decoration:
                                                    const BoxDecoration(
                                                  color: Color(kRed),
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                            ],
                                            Text(
                                              s(_d['statusDesc']),
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: match.live
                                                    ? const Color(kRed)
                                                    : const Color(
                                                        0xFFD6DAE1),
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.center,
                                          children: [
                                            scoreText(
                                                'awayScore', 'homeScore'),
                                            const SizedBox(width: 10),
                                            Column(
                                              children: [
                                                if (dateText.isNotEmpty)
                                                  Text(
                                                    dateText,
                                                    style: const TextStyle(
                                                      fontSize: 12.5,
                                                      color:
                                                          Color(0xFF9AA3B2),
                                                    ),
                                                  ),
                                                if (timeText.isNotEmpty)
                                                  Text(
                                                    timeText,
                                                    style: const TextStyle(
                                                      fontSize: 12.5,
                                                      color:
                                                          Color(0xFF9AA3B2),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(width: 10),
                                            scoreText(
                                                'homeScore', 'awayScore'),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                side('homeName', 'homeLogo', _homeRank, '主'),
                              ],
                            ),
                          );
                        },
                      ),
                      officialTabs(
                        labels: tabs,
                        selected: _tab,
                        selectedBlack: true,
                        onTap: (n) => setState(() => _tab = n),
                      ),
                      Expanded(
                        child: TabSwipe(
                          onPrev: () {
                            if (_tab > 0) setState(() => _tab--);
                          },
                          onNext: () {
                            if (_tab < tabs.length - 1) setState(() => _tab++);
                          },
                          child: RefreshIndicator(
                            onRefresh: _load,
                            color: const Color(kRed),
                            child: ListView(
                              physics: const AlwaysScrollableScrollPhysics(
                                parent: BouncingScrollPhysics(),
                              ),
                              padding: const EdgeInsets.only(bottom: 112),
                              children: [
                                if (esport && _tab == 0) ...[
                                  _scoreList(),
                                ] else if (esport) ...[
                                  sectionTitle('相关讨论'),
                                  if (_discuss.isEmpty)
                                    const Padding(
                                      padding: EdgeInsets.all(24),
                                      child: Center(child: Text('暂无讨论')),
                                    )
                                  else
                                    ..._discuss.map((post) => PostCard(post)),
                                ] else if (_tab == 0) ...[
                                  if (s(_d['meta']).isNotEmpty ||
                                      s(_d['raterText']).isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          16, 12, 16, 0),
                                      child: Text(
                                        [
                                          s(_d['meta']),
                                          s(_d['raterText']),
                                        ]
                                            .where((e) => e.isNotEmpty)
                                            .join('  ·  '),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF8A9099),
                                        ),
                                      ),
                                    ),
                                  if (quarter.isNotEmpty) ...[
                                    sectionTitle('单节比分'),
                                    dataTable(
                                      ['球队', ...l(quarter['labels']).map(s)],
                                      [
                                        [
                                          s(_d['awayName']),
                                          ...l(quarter['away']).map(s)
                                        ],
                                        [
                                          s(_d['homeName']),
                                          ...l(quarter['home']).map(s)
                                        ],
                                      ],
                                      firstWidth: 72,
                                      onRowTap: (r) => _openTeam(
                                        r == 0
                                            ? s(_d['awayName'])
                                            : s(_d['homeName']),
                                        r == 0
                                            ? s(_d['awayLogo'])
                                            : s(_d['homeLogo']),
                                      ),
                                    ),
                                  ],
                                  if (s(_d['report']).isNotEmpty) ...[
                                    sectionTitle('战报'),
                                    Card(
                                      child: Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            if (s(_d['reportTitle']).isNotEmpty)
                                              Text(
                                                s(_d['reportTitle']),
                                                style: const TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            const SizedBox(height: 8),
                                            Text(
                                              s(_d['report']),
                                              style: const TextStyle(
                                                  fontSize: 15, height: 1.7),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                  if (_maps(_d['events']).isNotEmpty) ...[
                                    sectionTitle(match.live ? '文字直播' : '比赛事件'),
                                    ..._maps(_d['events'])
                                        .reversed
                                        .take(200)
                                        .map(
                                          (e) => Card(
                                            child: ListTile(
                                              dense: true,
                                              onTap: () =>
                                                  setState(() => _tab = 2),
                                              leading: officialBadge(
                                                  e['quarter'] ?? ''),
                                              title: Text(e['event'] ?? ''),
                                              trailing: Text(
                                                e['score'] ?? '',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                  ],
                                  if (quarter.isEmpty &&
                                      s(_d['report']).isEmpty &&
                                      _maps(_d['events']).isEmpty)
                                    const Padding(
                                      padding: EdgeInsets.all(24),
                                      child: Center(child: Text('暂无战报')),
                                    ),
                                ] else if (_tab == 1) ...[
                                  _scoreList(),
                                ] else if (_tab == 2) ...[
                                  if (_maps(_d['teamStats']).isNotEmpty) ...[
                                    sectionTitle('球队统计'),
                                    Card(
                                      child: Padding(
                                        padding: const EdgeInsets.all(14),
                                        child: Column(
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    s(_d['awayName']),
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 90),
                                                Expanded(
                                                  child: Text(
                                                    s(_d['homeName']),
                                                    textAlign: TextAlign.end,
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 8),
                                            for (final st
                                                in _maps(_d['teamStats']))
                                              Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  vertical: 5,
                                                ),
                                                child: Row(
                                                  children: [
                                                    SizedBox(
                                                      width: 64,
                                                      child: Text(
                                                        st['away'] ?? '',
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                    ),
                                                    Expanded(
                                                      child: Column(
                                                        children: [
                                                          Text(
                                                            st['name'] ?? '',
                                                            style:
                                                                const TextStyle(
                                                              fontSize: 12,
                                                              color: Color(
                                                                  0xFF868D96),
                                                            ),
                                                          ),
                                                          const SizedBox(
                                                              height: 3),
                                                          Row(
                                                            children: [
                                                              Expanded(
                                                                child:
                                                                    LinearProgressIndicator(
                                                                  value: () {
                                                                    final a =
                                                                        double.tryParse(
                                                                              st['awayVal'] ?? '',
                                                                            ) ??
                                                                            0;
                                                                    final h =
                                                                        double.tryParse(
                                                                              st['homeVal'] ?? '',
                                                                            ) ??
                                                                            0;
                                                                    final total =
                                                                        a + h;
                                                                    return total ==
                                                                            0
                                                                        ? 0.5
                                                                        : a /
                                                                            total;
                                                                  }(),
                                                                  color: Color(
                                                                    0xFF868D96,
                                                                  ),
                                                                  backgroundColor:
                                                                      const Color(
                                                                              kRed)
                                                                          .withValues(
                                                                    alpha: .7,
                                                                  ),
                                                                  minHeight: 5,
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                    SizedBox(
                                                      width: 64,
                                                      child: Text(
                                                        st['home'] ?? '',
                                                        textAlign:
                                                            TextAlign.end,
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                  _boxTable(
                                    '${s(_d['awayName'])}技术统计',
                                    _maps(_d['awayBox']),
                                  ),
                                  _boxTable(
                                    '${s(_d['homeName'])}技术统计',
                                    _maps(_d['homeBox']),
                                  ),
                                  for (final lu in l(_d['lineups'])) ...[
                                    sectionTitle(
                                      '${s(m(lu)['team'])} 阵容 ${s(m(lu)['formation'])}',
                                    ),
                                    ..._maps(m(lu)['players']).map(
                                      (x) => Card(
                                        child: ListTile(
                                          onTap: () => _openPlayer(
                                            x['name'] ?? '',
                                            x['playerId'] ?? '',
                                            x['logo'] ?? '',
                                          ),
                                          leading: ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(20),
                                            child: netImg(x['logo'] ?? '',
                                                w: 40, h: 40),
                                          ),
                                          title: Text(
                                            '${x['number'] ?? ''} ${x['name'] ?? ''}',
                                          ),
                                          subtitle: Text(
                                            [
                                              x['starter'] ?? '',
                                              x['position'] ?? '',
                                              x['stats'] ?? '',
                                            ]
                                                .where((e) => e.isNotEmpty)
                                                .join(' · '),
                                          ),
                                          trailing: Text(
                                            x['score'] ?? '',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              color: Color(kRed),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                  if (_maps(_d['teamStats']).isEmpty &&
                                      _maps(_d['homeBox']).isEmpty &&
                                      l(_d['lineups']).isEmpty)
                                    const Padding(
                                      padding: EdgeInsets.all(24),
                                      child: Center(child: Text('暂无统计数据')),
                                    ),
                                ] else if (_tab == 3) ...[
                                  sectionTitle('相关讨论'),
                                  if (_discuss.isEmpty)
                                    const Padding(
                                      padding: EdgeInsets.all(24),
                                      child: Center(child: Text('暂无讨论')),
                                    )
                                  else
                                    ..._discuss.map((post) => PostCard(post)),
                                ] else ...[
                                  // 直播：有文字直播事件就展示真实事件，无数据如实空状态
                                  if (_maps(_d['events']).isEmpty)
                                    const Padding(
                                      padding: EdgeInsets.all(32),
                                      child: Center(
                                        child: Text(
                                          '暂无直播数据',
                                          style: TextStyle(
                                              color: Color(0xFF8A9099)),
                                        ),
                                      ),
                                    )
                                  else ...[
                                    sectionTitle(match.live ? '文字直播' : '比赛事件'),
                                    ..._maps(_d['events'])
                                        .reversed
                                        .take(200)
                                        .map(
                                          (e) => Card(
                                            child: ListTile(
                                              dense: true,
                                              leading: officialBadge(
                                                  e['quarter'] ?? ''),
                                              title: Text(e['event'] ?? ''),
                                              trailing: Text(
                                                e['score'] ?? '',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                  ],
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }
}

/// 评分条目：五星打分 + 评论 + 点亮
class ScoreItemPage extends StatefulWidget {
  final Map<String, String> item;
  final String league;
  final bool isBasketball;
  const ScoreItemPage(
    this.item, {
    super.key,
    this.league = 'NBA',
    this.isBasketball = false,
  });
  @override
  State<ScoreItemPage> createState() => _ScoreItemPageState();
}

class _ScoreItemPageState extends State<ScoreItemPage> {
  Map<String, String> _detail = {};
  List<Map<String, String>> _comments = [];
  bool _loading = true;
  bool _busy = false;
  int _myScore = 0;
  final _ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _detail = widget.item;
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        HupuApi.scoreItemDetail(
          widget.item['bizType'] ?? '',
          widget.item['bizNo'] ?? '',
        ),
        HupuApi.scoreComments(
          widget.item['bizType'] ?? '',
          widget.item['bizNo'] ?? '',
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _detail = {...widget.item, ...(results[0] as Map<String, String>)};
        _comments = results[1] as List<Map<String, String>>;
        _myScore = i(_detail['myScore']);
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _toast(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _rate(int star) async {
    if (_busy) return;
    setState(() => _busy = true);
    final score = star * 2;
    final err = _myScore == score
        ? await HupuApi.deleteScore(
            widget.item['bizType'] ?? '',
            widget.item['bizNo'] ?? '',
          )
        : await HupuApi.saveScore(
            widget.item['bizType'] ?? '',
            widget.item['bizNo'] ?? '',
            score,
          );
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      _toast(err);
    } else {
      setState(() => _myScore = _myScore == score ? 0 : score);
      _toast(_myScore == 0 ? '已取消评分' : '评分成功');
      _load();
    }
  }

  Future<void> _publish() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    final err = await HupuApi.publishScoreComment(
      widget.item['bizType'] ?? '',
      widget.item['bizNo'] ?? '',
      text,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      _toast(err);
    } else {
      _ctrl.clear();
      _toast('评论成功');
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(context, d['name'] ?? '评分'),
        body: Column(
          children: [
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                color: const Color(kRed),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    Builder(
                      builder: (context) {
                        final dark =
                            Theme.of(context).brightness == Brightness.dark;
                        final avg = double.tryParse(d['score'] ?? '') ?? 0;
                        return Container(
                          margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                          padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: dark
                                  ? const [Color(0xFF2A2226), Color(0xFF050505)]
                                  : const [Color(0xFFFFF1F2), Colors.white],
                            ),
                            border: Border.all(
                              color: dark
                                  ? const Color(0xFF3A3236)
                                  : const Color(0xFFF6DDE0),
                              width: 0.7,
                            ),
                          ),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(2),
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                          color: const Color(kRed)
                                              .withValues(alpha: .35),
                                          width: 1.5),
                                    ),
                                    child: ClipOval(
                                      child:
                                          netImg(d['logo'] ?? '', w: 62, h: 62),
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                d['name'] ?? '',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                    fontSize: 19,
                                                    fontWeight:
                                                        FontWeight.w800),
                                              ),
                                            ),
                                            if ((d['label'] ?? '')
                                                .isNotEmpty) ...[
                                              const SizedBox(width: 6),
                                              officialBadge(d['label']!),
                                            ],
                                          ],
                                        ),
                                        if ((d['stats'] ?? '').isNotEmpty)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 4),
                                            child: Text(
                                              d['stats']!,
                                              style: const TextStyle(
                                                  fontSize: 12.5,
                                                  height: 1.4,
                                                  color: Color(0xFF868D96)),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        d['score'] ?? '-',
                                        style: const TextStyle(
                                          fontSize: 34,
                                          height: 1.05,
                                          fontWeight: FontWeight.w900,
                                          color: Color(kRed),
                                        ),
                                      ),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          for (var star = 1; star <= 5; star++)
                                            Icon(
                                              avg >= star * 2 - 1
                                                  ? Icons.star
                                                  : Icons.star_border,
                                              size: 12,
                                              color: const Color(kRed),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${d['scoreCount'] ?? ''}人评分 · ${d['commentCount'] ?? ''}评论',
                                      style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF868D96)),
                                    ),
                                  ),
                                  if (widget.isBasketball &&
                                      (d['itemId'] ?? '').isNotEmpty)
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        foregroundColor: const Color(kRed),
                                        padding: EdgeInsets.zero,
                                        minimumSize: const Size(0, 28),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () => Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => PlayerPage(
                                            d['itemId']!,
                                            name: d['name'] ?? '',
                                            league: widget.league,
                                            logo: d['logo'] ?? '',
                                          ),
                                        ),
                                      ),
                                      child: const Text('球员详情 ›'),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Container(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  color: dark
                                      ? const Color(0xFF26262A)
                                      : const Color(0xFFF7F7F9),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  children: [
                                    const SizedBox(width: 14),
                                    Text(
                                      _myScore > 0
                                          ? '我的评分 $_myScore 分'
                                          : '点星打分',
                                      style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600),
                                    ),
                                    const Spacer(),
                                    for (var star = 1; star <= 5; star++)
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        iconSize: 28,
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                            minWidth: 36, minHeight: 36),
                                        icon: Icon(
                                          _myScore >= star * 2
                                              ? Icons.star
                                              : Icons.star_border,
                                          color: const Color(kRed),
                                        ),
                                        onPressed:
                                            _busy ? null : () => _rate(star),
                                      ),
                                    const SizedBox(width: 6),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    sectionTitle('评论'),
                    if (_loading)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_comments.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('暂无评论')),
                      )
                    else
                      ..._comments.map(
                        // 头像与昵称顶部对齐：旧版 ListTile leading 在高卡片
                        // 里垂直居中，头像跑到左下角。改 Row(start)。
                        (c) => Card(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                GestureDetector(
                                  onTap: (c['uid'] ?? '').isEmpty
                                      ? null
                                      : () => Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) => UserPage(
                                                c['uid']!,
                                                name: c['user'] ?? '',
                                                avatar: c['avatar'] ?? '',
                                              ),
                                            ),
                                          ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(18),
                                    child: netImg(c['avatar'] ?? '',
                                        w: 40, h: 40),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                            child: Text(
                                              c['user'] ?? '',
                                              softWrap: true,
                                              style: const TextStyle(
                                                  fontSize: 14.5,
                                                  fontWeight:
                                                      FontWeight.w600),
                                            ),
                                          ),
                                          if (i(c['score']) > 0) ...[
                                            const SizedBox(width: 6),
                                            Text(
                                              '${c['score']}分',
                                              style: const TextStyle(
                                                color: Color(kRed),
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(c['content'] ?? ''),
                                      if ((c['images'] ?? '').isNotEmpty)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 6),
                                          child: Wrap(
                                            spacing: 6,
                                            children: [
                                              for (final u
                                                  in (c['images'] ?? '')
                                                      .split('|')
                                                      .where(
                                                          (x) => x.isNotEmpty))
                                                GestureDetector(
                                                  onTap: () => Navigator.push(
                                                    context,
                                                    MaterialPageRoute(
                                                      builder: (_) =>
                                                          ImagePage(u),
                                                    ),
                                                  ),
                                                  child: ClipRRect(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            8),
                                                    child: netImg(u,
                                                        w: 90, h: 90),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      Row(
                                        children: [
                                          Text(
                                            c['date'] ?? '',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: Color(0xFF868D96),
                                            ),
                                          ),
                                          const Spacer(),
                                          TextButton.icon(
                                            icon: Icon(
                                              c['hasLight'] == '1'
                                                  ? Icons.thumb_up
                                                  : Icons.thumb_up_outlined,
                                              size: 16,
                                              color: const Color(kRed),
                                            ),
                                            label: Text(c['lights'] ?? '0'),
                                            onPressed: () async {
                                              final on = c['hasLight'] != '1';
                                              final err = await HupuApi
                                                  .lightScoreComment(
                                                c['subjectId'] ?? '',
                                                c['commentId'] ?? '',
                                                on,
                                              );
                                              if (err != null) {
                                                _toast(err);
                                              } else if (mounted) {
                                                setState(() {
                                                  c['hasLight'] =
                                                      on ? '1' : '';
                                                  c['lights'] =
                                                      '${i(c['lights']) + (on ? 1 : -1)}';
                                                });
                                              }
                                            },
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ctrl,
                        decoration: InputDecoration(
                          hintText: '写评论',
                          filled: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onSubmitted: (_) => _publish(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(kRed),
                      ),
                      onPressed: _busy ? null : _publish,
                      child: const Text('发送'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 球员详情（官方 App 标准）：头部资料 + 数据/投篮/生涯/比赛/动态/资料
class PlayerPage extends StatefulWidget {
  final String playerId;
  final String name;
  final String league;
  final String logo;
  const PlayerPage(
    this.playerId, {
    super.key,
    this.name = '',
    this.league = 'NBA',
    this.logo = '',
  });
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  static const _tabs = ['数据', '投篮', '生涯', '比赛', '动态', '资料'];
  Map<String, dynamic> _d = {};
  bool _loading = true;
  Object? _error;
  String _season = '';
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await HupuApi.playerDetail(
        widget.playerId,
        widget.league,
        season: _season,
      );
      if (!mounted) return;
      setState(() {
        _d = d;
        if (_season.isEmpty) _season = s(d['season']);
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  List<Map<String, String>> _maps(String key) =>
      l(_d[key]).map((e) => m(e).map((k, v) => MapEntry(k, s(v)))).toList();

  Widget _empty(String text) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 36),
          child: Center(
            child: Text(
              text,
              style: const TextStyle(color: Color(0xFF8A8F98), fontSize: 13.5),
            ),
          ),
        ),
      );

  // 官方赛季胶囊选择器（红字红描边）
  Widget _seasonPicker(List<String> seasons) {
    if (seasons.isEmpty) return const SizedBox.shrink();
    final cur = seasons.contains(_season) ? _season : seasons.first;
    return PopupMenuButton<String>(
      initialValue: cur,
      onSelected: (v) {
        if (v == _season) return;
        setState(() => _season = v);
        _load();
      },
      itemBuilder: (_) => [
        for (final x in seasons)
          PopupMenuItem(
            value: x,
            child: Row(
              children: [
                if (x == cur)
                  const Icon(Icons.check, size: 16, color: Color(kRed))
                else
                  const SizedBox(width: 16),
                const SizedBox(width: 6),
                Text('$x 赛季'),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(kRed).withValues(alpha: .07),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: const Color(kRed).withValues(alpha: .35),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$cur 赛季',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(kRed),
              ),
            ),
            const SizedBox(width: 3),
            const Icon(
              Icons.keyboard_arrow_down,
              size: 16,
              color: Color(kRed),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final name = s(_d['name']).isEmpty ? widget.name : s(_d['name']);
    final dark = Theme.of(context).brightness == Brightness.dark;
    const grey = Color(0xFF868D96);
    return Container(
      color: dark ? const Color(0xFF050505) : Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: netImg(
              s(_d['photo']).isEmpty ? widget.logo : s(_d['photo']),
              w: 92,
              h: 114,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (s(_d['number']).isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(
                        '#${s(_d['number'])}',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Color(kRed),
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(kRed).withValues(alpha: .09),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        widget.league.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(kRed),
                        ),
                      ),
                    ),
                  ],
                ),
                if (s(_d['engName']).isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    s(_d['engName']),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: grey),
                  ),
                ],
                const SizedBox(height: 7),
                Text(
                  [
                    s(_d['team']),
                    s(_d['position']),
                    if (s(_d['age']).isNotEmpty) '${s(_d['age'])}岁',
                  ].where((e) => e.isNotEmpty).join(' · '),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    if (s(_d['height']).isNotEmpty) '身高 ${s(_d['height'])}',
                    if (s(_d['weight']).isNotEmpty) '体重 ${s(_d['weight'])}',
                    if (s(_d['wingspan']).isNotEmpty) '臂展 ${s(_d['wingspan'])}',
                    if (s(_d['salary']).isNotEmpty) '年薪 ${s(_d['salary'])}',
                  ].join(' · '),
                  style: const TextStyle(fontSize: 12, color: grey),
                ),
                if (s(_d['alias']).isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '别名 ${s(_d['alias'])}',
                    style: const TextStyle(fontSize: 12, color: grey),
                  ),
                ],
                if (s(_d['tagName']).isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: dark
                          ? const Color(0xFF1E1E22)
                          : const Color(0xFFF0F1F3),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      s(_d['tagThreadCount']).isEmpty ||
                              s(_d['tagThreadCount']) == '0'
                          ? s(_d['tagName'])
                          : '${s(_d['tagName'])} · ${s(_d['tagThreadCount'])} 帖',
                      style: const TextStyle(fontSize: 11.5, color: grey),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (s(_d['teamLogo']).isNotEmpty)
            GestureDetector(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => TeamPage(
                    s(_d['team']),
                    logo: s(_d['teamLogo']),
                    league: widget.league,
                  ),
                ),
              ),
              child: netImg(
                s(_d['teamLogo']),
                w: 44,
                h: 44,
                fit: BoxFit.contain,
              ),
            ),
        ],
      ),
    );
  }

  // 官方指标格：小灰名 + 大数值 + 联盟排名
  Widget _metricGrid(List<Map<String, String>> items) {
    return LayoutBuilder(
      builder: (context, c) {
        final cols = c.maxWidth > 720 ? 5 : (c.maxWidth > 520 ? 4 : 3);
        final w = (c.maxWidth - 24 - (cols - 1) * 8) / cols;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final x in items)
                Container(
                  width: w,
                  padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
                  decoration: BoxDecoration(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? const Color(0xFF050505)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF1E1E22)
                          : const Color(0xFFEDEEF0),
                      width: 0.5,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        x['name'] ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF8A8F98),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Flexible(
                            child: Text(
                              x['value'] ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if ((x['rank'] ?? '').isNotEmpty) ...[
                            const SizedBox(width: 5),
                            Text(
                              x['rank']!,
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: Color(kRed),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _dataTab(List<String> seasons) {
    final metrics = _maps('metrics');
    final groups = <String, List<Map<String, String>>>{};
    for (final x in metrics) {
      groups
          .putIfAbsent(
            (x['group'] ?? '').isEmpty ? '基础数据' : x['group']!,
            () => [],
          )
          .add(x);
    }
    // 核心数据条：得分/篮板/助攻/抢断/盖帽优先
    final core = <Map<String, String>>[];
    for (final key in ['得分', '篮板', '助攻', '抢断', '盖帽']) {
      for (final x in metrics) {
        if ((x['name'] ?? '').contains(key) && !core.contains(x)) {
          core.add(x);
          break;
        }
      }
    }
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
        child: Row(children: [_seasonPicker(seasons)]),
      ),
      if (metrics.isEmpty)
        _empty('该赛季暂无数据')
      else ...[
        if (core.length >= 3) ...[
          sectionTitle('核心数据'),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                children: [
                  for (var n = 0; n < core.length; n++) ...[
                    if (n > 0)
                      Container(
                        width: 0.5,
                        height: 36,
                        color: const Color(0xFFE9EAED),
                      ),
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            core[n]['value'] ?? '',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: Color(kRed),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            core[n]['name'] ?? '',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF8A8F98),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        for (final entry in groups.entries) ...[
          sectionTitle(entry.key),
          _metricGrid(entry.value),
        ],
      ],
    ];
  }

  List<Widget> _shotTab(List<String> seasons) {
    final zones = _maps('zones');
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
        child: Row(children: [_seasonPicker(seasons)]),
      ),
      if (zones.isEmpty)
        _empty('该赛季暂无投篮数据')
      else ...[
        sectionTitle('投篮分布'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                HotMap(zones),
                const SizedBox(height: 10),
                const Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 14,
                  children: [
                    _LegendDot(Color(0xFFFF781F), '高于平均'),
                    _LegendDot(Color(0xFFFFD600), '平均'),
                    _LegendDot(Color(0xFF45B5F5), '低于平均'),
                    Text(
                      '颜色越深命中率越高',
                      style: TextStyle(
                        fontSize: 11,
                        color: Color(0xFF868D96),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        sectionTitle('分区命中率'),
        dataTable(
          const ['区域', '命中/出手', '命中率', '水平'],
          [
            for (final z in zones)
              [
                '区域 ${z['area']}',
                '${z['fgm']}/${z['fgs']}',
                z['fgp'] ?? '',
                z['level'] == '1'
                    ? '高于平均'
                    : z['level'] == '3'
                        ? '低于平均'
                        : '平均',
              ],
          ],
          firstWidth: 82,
        ),
      ],
    ];
  }

  List<Widget> _careerTab() {
    final awards = _maps('awards');
    final career = m(_d['career']);
    final rows = l(career['rows']).map((r) => l(r).map(s).toList()).toList();
    return [
      if (awards.isNotEmpty) ...[
        sectionTitle('荣誉'),
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth > 640 ? 3 : 2;
            final w = (c.maxWidth - 24 - (cols - 1) * 8) / cols;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final a in awards)
                    Container(
                      width: w,
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xFF050505)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xFF1E1E22)
                              : const Color(0xFFEDEEF0),
                          width: 0.5,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.emoji_events,
                                size: 15,
                                color: Colors.orange,
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  a['name'] ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if ((a['count'] ?? '').isNotEmpty &&
                                  a['count'] != '1')
                                Text(
                                  '×${a['count']}',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(kRed),
                                  ),
                                ),
                            ],
                          ),
                          if ((a['years'] ?? '').isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              a['years']!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF8A8F98),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
      sectionTitle('历年赛季'),
      if (rows.isEmpty)
        _empty('暂无生涯数据')
      else
        dataTable(
          l(career['headers']).map(s).toList(),
          rows,
          firstWidth: 82,
          onRowTap: (r) {
            final raw = rows[r].isEmpty ? '' : rows[r].first;
            final parts = raw.split('-');
            var season = raw;
            if (parts.length == 2 && parts[0].length == 2) {
              season = '20${parts[0]}-20${parts[1]}';
            }
            final seasons = l(_d['seasons']).map(s).toList();
            if (season.contains('-') && seasons.contains(season)) {
              setState(() {
                _season = season;
                _tab = 0;
              });
              _load();
            }
          },
        ),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Text(
          '点任意赛季查看该季数据',
          style: TextStyle(fontSize: 11.5, color: Color(0xFF8A8F98)),
        ),
      ),
    ];
  }

  List<Widget> _gamesTab(List<String> seasons) {
    final gameLog = m(_d['gameLog']);
    final rows = l(gameLog['rows']).map((r) => l(r).map(s).toList()).toList();
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
        child: Row(
          children: [
            _seasonPicker(seasons),
            const Spacer(),
            const Text(
              '点对手查看球队',
              style: TextStyle(fontSize: 11.5, color: Color(0xFF8A8F98)),
            ),
          ],
        ),
      ),
      sectionTitle('逐场比赛'),
      if (rows.isEmpty)
        _empty('该赛季暂无比赛记录')
      else
        dataTable(
          l(gameLog['headers']).map(s).toList(),
          rows,
          firstWidth: 82,
          onRowTap: (r) {
            final opponent = rows[r].length > 2 ? rows[r][2] : '';
            if (opponent.isNotEmpty && opponent != '-') {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => TeamPage(opponent, league: widget.league),
                ),
              );
            }
          },
        ),
    ];
  }

  List<Widget> _newsTab() {
    final news = _maps('news');
    if (news.isEmpty) return [const SizedBox(height: 12), _empty('暂无动态')];
    return [
      const SizedBox(height: 8),
      for (final n in news)
        Card(
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => PostPage(Post(n['tid']!, n['title']!)),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          n['title']!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            height: 1.35,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Row(
                          children: [
                            if ((n['time'] ?? '').isNotEmpty)
                              Text(
                                n['time']!,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFF8A8F98),
                                ),
                              ),
                            const SizedBox(width: 12),
                            const Icon(
                              Icons.chat_bubble_outline,
                              size: 13,
                              color: Color(0xFF8A8F98),
                            ),
                            const SizedBox(width: 3),
                            Text(
                              n['replies'] ?? '0',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Color(0xFF8A8F98),
                              ),
                            ),
                            const SizedBox(width: 12),
                            const Icon(
                              Icons.thumb_up_outlined,
                              size: 13,
                              color: Color(0xFF8A8F98),
                            ),
                            const SizedBox(width: 3),
                            Text(
                              n['lights'] ?? '0',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Color(0xFF8A8F98),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if ((n['img'] ?? '').isNotEmpty) ...[
                    const SizedBox(width: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: netImg(n['img']!, w: 108, h: 81),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
    ];
  }

  List<Widget> _infoTab() {
    final infos = <(String, String)>[
      ('出生日期', s(_d['birth'])),
      ('国籍/地区', s(_d['country'])),
      ('籍贯', s(_d['native'])),
      ('大学', s(_d['college'])),
      ('高中', s(_d['highSchool'])),
      ('选秀', s(_d['draft'])),
      ('身高', s(_d['height'])),
      ('体重', s(_d['weight'])),
      ('臂展', s(_d['wingspan'])),
      ('站立摸高', s(_d['reach'])),
      ('年薪', s(_d['salary'])),
      ('合同', s(_d['contract'])),
    ].where((e) => e.$2.isNotEmpty).toList();
    final history = _maps('teamHistory');
    final injuries = _maps('injuries');
    final dark = Theme.of(context).brightness == Brightness.dark;
    return [
      sectionTitle('个人资料'),
      if (infos.isEmpty)
        _empty('暂无资料')
      else
        Card(
          child: Column(
            children: [
              for (var n = 0; n < infos.length; n++)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: n.isOdd
                        ? (dark
                            ? const Color(0xFF232325)
                            : const Color(0xFFFAFAFB))
                        : Colors.transparent,
                    borderRadius: BorderRadius.vertical(
                      top: n == 0 ? const Radius.circular(8) : Radius.zero,
                      bottom: n == infos.length - 1
                          ? const Radius.circular(8)
                          : Radius.zero,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 84,
                        child: Text(
                          infos[n].$1,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF8A8F98),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          infos[n].$2,
                          style: const TextStyle(
                            fontSize: 13.5,
                            height: 1.45,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      if (s(_d['bio']).isNotEmpty) ...[
        sectionTitle('简介'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              s(_d['bio']),
              style: const TextStyle(fontSize: 13.5, height: 1.65),
            ),
          ),
        ),
      ],
      if (history.isNotEmpty) ...[
        sectionTitle('效力球队'),
        Card(
          child: Column(
            children: [
              for (var n = 0; n < history.length; n++) ...[
                if (n > 0)
                  const Divider(height: 0.5, indent: 14, endIndent: 14),
                InkWell(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TeamPage(
                        history[n]['name']!,
                        logo: history[n]['logo'] ?? '',
                        league: (history[n]['league'] ?? '').isEmpty
                            ? widget.league
                            : history[n]['league']!,
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        if ((history[n]['logo'] ?? '').isNotEmpty) ...[
                          netImg(
                            history[n]['logo']!,
                            w: 26,
                            h: 26,
                            fit: BoxFit.contain,
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Text(
                            history[n]['name']!,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          history[n]['league'] ?? '',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF8A8F98),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.chevron_right,
                          size: 17,
                          color: Color(0xFFC3C7CE),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
      if (injuries.isNotEmpty) ...[
        sectionTitle('伤病记录'),
        Card(
          child: Column(
            children: [
              for (var n = 0; n < injuries.length; n++) ...[
                if (n > 0)
                  const Divider(height: 0.5, indent: 14, endIndent: 14),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 96,
                        child: Text(
                          injuries[n]['date'] ?? '',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF8A8F98),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              [
                                injuries[n]['part'] ?? '',
                                injuries[n]['detail'] ?? '',
                              ].where((e) => e.isNotEmpty).join(' · '),
                              style: const TextStyle(
                                fontSize: 13.5,
                                height: 1.45,
                              ),
                            ),
                            if ((injuries[n]['status'] ?? '').isNotEmpty)
                              Text(
                                injuries[n]['status']!,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(kRed),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final seasons = l(_d['seasons']).map(s).toList();
    final content = switch (_tab) {
      1 => _shotTab(seasons),
      2 => _careerTab(),
      3 => _gamesTab(seasons),
      4 => _newsTab(),
      5 => _infoTab(),
      _ => _dataTab(seasons),
    };
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(
          context,
          s(_d['name']).isEmpty ? widget.name : s(_d['name']),
        ),
        body: _loading
            ? skeletonList()
            : _error != null
                ? errorRetry(_error!, _load)
                : Column(
                    children: [
                      _header(),
                      officialTabs(
                        labels: _tabs,
                        selected: _tab,
                        expand: true,
                        onTap: (n) => setState(() => _tab = n),
                      ),
                      Expanded(
                        child: TabSwipe(
                          onPrev:
                              _tab > 0 ? () => setState(() => _tab--) : null,
                          onNext: _tab < _tabs.length - 1
                              ? () => setState(() => _tab++)
                              : null,
                          child: RefreshIndicator(
                            onRefresh: _load,
                            color: const Color(kRed),
                            child: ListView(
                              physics: const AlwaysScrollableScrollPhysics(
                                parent: BouncingScrollPhysics(),
                              ),
                              padding: const EdgeInsets.only(bottom: 112),
                              children: content,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }
}

// ---------- 用户个人中心 / 球队 / 大图 ----------
class UserPage extends StatefulWidget {
  final String uid;
  final String name;
  final String avatar;
  const UserPage(this.uid, {super.key, this.name = '', this.avatar = ''});
  @override
  State<UserPage> createState() => _UserPageState();
}

class _UserPageState extends State<UserPage> {
  Map<String, String> _profile = {};
  List<Post> _posts = [];
  List<Map<String, String>> _replies = [];
  int _tab = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String _next = '';
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    if (more) {
      if (_loadingMore || _next.isEmpty) return;
      setState(() => _loadingMore = true);
    } else {
      setState(() {
        _loading = true;
        _error = null;
        _next = '0';
      });
    }
    try {
      final d = await HupuApi.userSpace(
        widget.uid,
        tab: _tab,
        maxTime: more ? _next : '0',
      );
      if (!mounted) return;
      setState(() {
        _profile = m(d['profile']).map((k, v) => MapEntry(k, s(v)));
        final posts = (d['posts'] as List).cast<Post>();
        final replies = (d['replies'] as List).cast<Map<String, String>>();
        if (more) {
          final seen = _posts.map((e) => e.tid).toSet();
          _posts = [..._posts, ...posts.where((e) => seen.add(e.tid))];
          _replies = [..._replies, ...replies];
        } else {
          _posts = posts;
          _replies = replies;
        }
        _next = s(d['next']);
        _loading = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = more ? null : e;
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _profile;
    Widget stat(String label, String value) => Expanded(
          child: Column(
            children: [
              Text(
                value.isEmpty ? '0' : value,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              Text(
                label,
                style: const TextStyle(fontSize: 11, color: Color(0xFF868D96)),
              ),
            ],
          ),
        );
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(context, '个人中心'),
        body: _loading
            ? skeletonList()
            : _error != null
                ? errorRetry(_error!, _load)
                : NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (n.metrics.pixels > n.metrics.maxScrollExtent - 600) {
                        _load(more: true);
                      }
                      return false;
                    },
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: const EdgeInsets.only(bottom: 112),
                      children: [
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(34),
                                      child: netImg(
                                        (p['avatar'] ?? '').isEmpty
                                            ? widget.avatar
                                            : p['avatar']!,
                                        w: 68,
                                        h: 68,
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  (p['name'] ?? '').isEmpty
                                                      ? widget.name
                                                      : p['name']!,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 19,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                              ),
                                              if ((p['level'] ?? '').isNotEmpty)
                                                Container(
                                                  margin: const EdgeInsets.only(
                                                    left: 8,
                                                  ),
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 6,
                                                    vertical: 1,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: Colors.orange
                                                        .withValues(
                                                      alpha: .15,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            4),
                                                  ),
                                                  child: Text(
                                                    p['level']!,
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      color: Colors.orange,
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                          Text(
                                            'ID ${widget.uid}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFF868D96),
                                            ),
                                          ),
                                          Text(
                                            [
                                              p['location'] ?? '',
                                              p['reg'] ?? ''
                                            ]
                                                .where((e) => e.isNotEmpty)
                                                .join(' · '),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFF868D96),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                Row(
                                  children: [
                                    stat('关注', p['follow'] ?? ''),
                                    stat('粉丝', p['fans'] ?? ''),
                                    stat('发帖', p['posts'] ?? ''),
                                    stat('回帖', p['replies'] ?? ''),
                                    stat('被推荐', p['recommend'] ?? ''),
                                    stat('被点亮', p['lights'] ?? ''),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                          child: SegmentedButton<int>(
                            segments: const [
                              ButtonSegment(value: 0, label: Text('帖子')),
                              ButtonSegment(value: 1, label: Text('回复')),
                            ],
                            selected: {_tab},
                            onSelectionChanged: (v) {
                              setState(() => _tab = v.first);
                              _load();
                            },
                          ),
                        ),
                        if (_tab == 0)
                          ..._posts.map((post) => PostCard(post))
                        else
                          ..._replies.map(
                            (r) => Card(
                              child: ListTile(
                                title: Text(
                                  r['content'] ?? '',
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  r['title'] ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: Text(
                                  '亮了 ${r['lights'] ?? '0'}',
                                  style: const TextStyle(color: Color(kRed)),
                                ),
                                onTap: (r['tid'] ?? '').isEmpty
                                    ? null
                                    : () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => PostPage(
                                              Post(r['tid']!, r['title'] ?? ''),
                                            ),
                                          ),
                                        ),
                              ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.all(20),
                          child: Center(
                            child: _loadingMore
                                ? const CircularProgressIndicator()
                                : Text(_next.isEmpty ? '没有更多了' : '上滑加载更多'),
                          ),
                        ),
                      ],
                    ),
                  ),
      ),
    );
  }
}

class TeamPage extends StatefulWidget {
  final String name;
  final String logo;
  final String league;
  final String teamId;
  const TeamPage(
    this.name, {
    super.key,
    this.logo = '',
    this.league = 'nba',
    this.teamId = '',
  });
  @override
  State<TeamPage> createState() => _TeamPageState();
}

class _TeamPageState extends State<TeamPage> {
  static const _tabs = ['资讯', '赛程', '球员', '数据', '薪资', '队史'];
  int _tab = 0;
  Map<String, dynamic>? _d;
  List<Post> _fallbackPosts = [];
  List<MatchItem> _fallbackMatches = [];
  bool _loading = true;
  Object? _error;
  String _league = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      var league = widget.league.toLowerCase();
      var teamId = widget.teamId;
      if (teamId.isEmpty) {
        final resolved = ExtraApi.resolveTeam(widget.name, league);
        if (resolved != null) {
          league = resolved.$1;
          teamId = resolved.$2;
        }
      }
      _league = league;
      if ((league == 'nba' || league == 'cba') && teamId.isNotEmpty) {
        final d = await ExtraApi.teamEntry(league, teamId);
        if (!mounted) return;
        setState(() {
          _d = d;
          _loading = false;
        });
        return;
      }
      // 非 NBA/CBA 球队：资讯 + 赛程兜底
      final results = await Future.wait([
        HupuApi.search(widget.name).catchError((_) => <Post>[]),
        HupuApi.schedule(league.isEmpty ? 'nba' : league)
            .catchError((_) => <(String, List<MatchItem>)>[]),
      ]);
      if (!mounted) return;
      final days = results[1] as List<(String, List<MatchItem>)>;
      setState(() {
        _fallbackPosts = results[0] as List<Post>;
        _fallbackMatches = days
            .expand((d) => d.$2)
            .where(
              (match) => match.sides.any((side) => side['name'] == widget.name),
            )
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Map<String, String> get _header =>
      m(_d?['header']).map((k, v) => MapEntry(k, s(v)));

  String get _title =>
      (_header['name'] ?? '').isEmpty ? widget.name : _header['name']!;

  Widget _headerCard() {
    final h = _header;
    final rank = h['rank'] ?? '';
    final area = (h['area'] ?? '').toUpperCase();
    final rankText = rank.isEmpty || rank == '0'
        ? ''
        : area == 'W'
            ? '西部第 $rank'
            : area == 'E'
                ? '东部第 $rank'
                : '第 $rank';
    final record =
        (h['wins'] ?? '').isEmpty ? '' : '${h['wins']}胜 ${h['losses']}负';
    final homeAway = (h['homeWins'] ?? '').isEmpty
        ? ''
        : '主场 ${h['homeWins']}-${h['homeLosses']} · 客场 ${h['awayWins']}-${h['awayLosses']}';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            netImg(
              (h['logo'] ?? '').isEmpty ? widget.logo : h['logo']!,
              w: 64,
              h: 64,
              fit: BoxFit.contain,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _title,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if ((h['fullName'] ?? '').isNotEmpty &&
                      h['fullName'] != _title)
                    Text(
                      h['fullName']!,
                      style: const TextStyle(color: Color(0xFF868D96)),
                    ),
                  Text(
                    [
                      rankText,
                      record,
                      homeAway,
                    ].where((x) => x.isNotEmpty).join(' · '),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    [
                      h['arena'] ?? '',
                      if ((h['followed'] ?? '').isNotEmpty)
                        '关注 ${h['followed']}',
                    ].where((x) => x.isNotEmpty).join(' · '),
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF868D96),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _newsTab() {
    final news =
        _d == null ? _fallbackPosts : (_d!['news'] as List).cast<Post>();
    if (news.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: Text('暂无资讯')),
        ),
      ];
    }
    return news.map((p) => PostCard(p)).toList();
  }

  List<Widget> _scheduleTab() {
    final matches = _d == null
        ? _fallbackMatches
        : (_d!['matches'] as List).cast<MatchItem>();
    if (matches.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: Text('暂无赛程')),
        ),
      ];
    }
    // 定位到最近一场未结束比赛附近展示全赛季
    return matches.map((match) => MatchCard(match)).toList();
  }

  List<Widget> _playersTab() {
    final players = l(_d?['players'])
        .map((e) => m(e).map((k, v) => MapEntry(k, s(v))))
        .toList()
      ..sort(
        (a, b) => (double.tryParse(b['pts'] ?? '') ?? -1).compareTo(
          double.tryParse(a['pts'] ?? '') ?? -1,
        ),
      );
    final managers = l(_d?['managers'])
        .map((e) => m(e).map((k, v) => MapEntry(k, s(v))))
        .toList();
    if (players.isEmpty && managers.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: Text('暂无球员数据')),
        ),
      ];
    }
    return [
      if (managers.isNotEmpty) ...[
        sectionTitle('教练组'),
        ...managers.map(
          (x) => Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundImage: (x['photo'] ?? '').isEmpty
                    ? null
                    : NetImageProvider(x['photo']!),
              ),
              title: Text(x['name'] ?? ''),
              subtitle: Text(
                [
                  x['category'] ?? '',
                  x['engName'] ?? '',
                ].where((e) => e.isNotEmpty).join(' · '),
              ),
            ),
          ),
        ),
      ],
      sectionTitle('球员阵容'),
      dataTable(
        const [
          '球员',
          '号码',
          '位置',
          '首发',
          '时间',
          '得分',
          '篮板',
          '助攻',
          '命中率',
          '三分率',
          '罚球率',
          '抢断',
          '盖帽',
          '失误',
        ],
        [
          for (final x in players)
            [
              '${x['name']}${x['injured'] == '1' ? '（伤）' : ''}',
              x['number'] ?? '',
              x['position'] ?? '',
              x['games'] ?? '',
              x['mins'] ?? '',
              x['pts'] ?? '',
              x['reb'] ?? '',
              x['ast'] ?? '',
              x['fgp'] ?? '',
              x['tpp'] ?? '',
              x['ftp'] ?? '',
              x['stl'] ?? '',
              x['blk'] ?? '',
              x['to'] ?? '',
            ],
        ],
        firstWidth: 96,
        onRowTap: (r) {
          final x = players[r];
          if ((x['id'] ?? '').isNotEmpty) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => PlayerPage(
                  x['id']!,
                  name: x['name'] ?? '',
                  league: _league.toUpperCase(),
                  logo: x['avatar'] ?? '',
                ),
              ),
            );
          }
        },
      ),
    ];
  }

  List<Widget> _statsTab() {
    List<Widget> metricsSection(String title, dynamic arr) {
      final items =
          l(arr).map((e) => m(e).map((k, v) => MapEntry(k, s(v)))).toList();
      if (items.isEmpty) return [];
      final groups = <String, List<Map<String, String>>>{};
      for (final x in items) {
        groups.putIfAbsent(x['category'] ?? '其他数据', () => []).add(x);
      }
      return [
        sectionTitle(title),
        for (final entry in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                entry.key,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Color(kRed),
                ),
              ),
            ),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final x in entry.value)
                    Container(
                      width: 104,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest
                            .withValues(alpha: .5),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        children: [
                          Text(
                            x['quota'] ?? '',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            x['name'] ?? '',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF868D96),
                            ),
                          ),
                          if ((x['rank'] ?? '').isNotEmpty && x['rank'] != '0')
                            Text(
                              '联盟第${x['rank']}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(kRed),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ];
    }

    final season = s(_d?['season']);
    final widgets = <Widget>[
      if (season.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            '$season 赛季',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ...metricsSection('常规赛数据', _d?['regularStats']),
      ...metricsSection('季后赛数据', _d?['playoffStats']),
    ];
    // 历史数据矩阵
    void addHistory(String title, dynamic raw) {
      final rows = l(raw).map((r) => l(r).map(s).toList()).toList();
      if (rows.length < 2) return;
      widgets.add(sectionTitle(title));
      widgets.add(dataTable(rows.first, rows.skip(1).toList(), firstWidth: 82));
    }

    addHistory('历史场均（常规赛）', _d?['historyAvgRegular']);
    addHistory('历史场均（季后赛）', _d?['historyAvgPlayoff']);
    addHistory('历史总计（常规赛）', _d?['historySumRegular']);
    addHistory('历史总计（季后赛）', _d?['historySumPlayoff']);
    if (widgets.length <= 1) {
      return [
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: Text('暂无球队数据')),
        ),
      ];
    }
    return widgets;
  }

  List<Widget> _salaryTab() {
    final salary = m(_d?['salary']);
    final plates = l(salary['plates']);
    final heads = l(salary['heads']).map(s).toList();
    final items = l(salary['items']);
    if (plates.isEmpty && items.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: Text('暂无薪资数据')),
        ),
      ];
    }
    return [
      if (s(salary['date']).isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            '更新于 ${s(salary['date'])}',
            style: const TextStyle(fontSize: 12, color: Color(0xFF868D96)),
          ),
        ),
      if (plates.isNotEmpty) ...[
        sectionTitle('薪资结构'),
        ...plates.map((e) {
          final plate = m(e);
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          s(plate['title']),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      Text(
                        s(plate['value']),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: Color(kRed),
                        ),
                      ),
                      if (s(plate['rank']).isNotEmpty)
                        Text(
                          '  联盟第${s(plate['rank'])}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF868D96),
                          ),
                        ),
                    ],
                  ),
                  for (final d in l(plate['details']))
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(
                        children: [
                          Expanded(child: Text(s(m(d)['name']))),
                          Text(s(m(d)['value'])),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        }),
      ],
      if (items.isNotEmpty) ...[
        sectionTitle('球员薪资'),
        dataTable(
          ['球员', '年龄', ...heads],
          [
            for (final e in items)
              [
                s(m(e)['name']),
                s(m(e)['age']),
                for (final c in l(m(e)['cells']))
                  [
                    s(m(c)['salary']),
                    if (s(m(c)['option']).isNotEmpty) s(m(c)['option']),
                    if (s(m(c)['restricted']).isNotEmpty) s(m(c)['restricted']),
                  ].join(' '),
              ],
          ],
          firstWidth: 96,
          onRowTap: (r) {
            final item = m(items[r]);
            if (s(item['id']).isNotEmpty) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PlayerPage(
                    s(item['id']),
                    name: s(item['name']),
                    league: _league.toUpperCase(),
                    logo: s(item['avatar']),
                  ),
                ),
              );
            }
          },
        ),
      ],
    ];
  }

  List<Widget> _historyTab() {
    final honors = l(_d?['honors'])
        .map((e) => m(e).map((k, v) => MapEntry(k, s(v))))
        .toList();
    final retired = l(_d?['retired'])
        .map((e) => m(e).map((k, v) => MapEntry(k, s(v))))
        .toList();
    List<Widget> records(String title, dynamic arr) {
      final items =
          l(arr).map((e) => m(e).map((k, v) => MapEntry(k, s(v)))).toList();
      if (items.isEmpty) return [];
      return [
        sectionTitle(title),
        ...items.map(
          (x) => Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundImage: (x['photo'] ?? '').isEmpty
                    ? null
                    : NetImageProvider(x['photo']!),
              ),
              title: Text(x['name'] ?? ''),
              subtitle: Text(x['player'] ?? ''),
              trailing: Text(
                x['value'] ?? '',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: Color(kRed),
                ),
              ),
            ),
          ),
        ),
      ];
    }

    final widgets = <Widget>[
      if (honors.isNotEmpty) ...[
        sectionTitle('球队荣誉'),
        ...honors.map(
          (x) => Card(
            child: ListTile(
              leading: const Icon(Icons.emoji_events, color: Color(kRed)),
              title: Text(x['title'] ?? ''),
              subtitle: Text(x['seasons'] ?? ''),
            ),
          ),
        ),
      ],
      ...records('队史纪录（常规赛）', _d?['recordsRegular']),
      ...records('队史纪录（季后赛）', _d?['recordsPlayoff']),
      if (retired.isNotEmpty) ...[
        sectionTitle('退役球衣'),
        dataTable(
          const ['号码', '球员', '位置', '生涯', '退役'],
          [
            for (final x in retired)
              [
                x['number'] ?? '',
                x['name'] ?? '',
                x['position'] ?? '',
                x['career'] ?? '',
                x['retired'] ?? '',
              ],
          ],
          firstWidth: 64,
        ),
      ],
    ];
    if (widgets.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: Text('暂无队史数据')),
        ),
      ];
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    final hasEntry = _d != null;
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(
          context,
          _title,
          actions: [
            IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
          ],
        ),
        body: _loading
            ? skeletonList()
            : _error != null
                ? errorRetry(_error!, _load)
                : Column(
                    children: [
                      _headerCard(),
                      if (hasEntry)
                        officialTabs(
                          labels: _tabs,
                          selected: _tab,
                          expand: true,
                          onTap: (n) => setState(() => _tab = n),
                        ),
                      Expanded(
                        child: TabSwipe(
                          onPrev: () {
                            if (_tab > 0) setState(() => _tab--);
                          },
                          onNext: () {
                            if (_tab < _tabs.length - 1) {
                              setState(() => _tab++);
                            }
                          },
                          child: RefreshIndicator(
                            onRefresh: _load,
                            color: const Color(kRed),
                            child: ListView(
                              physics: const AlwaysScrollableScrollPhysics(
                                parent: BouncingScrollPhysics(),
                              ),
                              padding: const EdgeInsets.only(bottom: 112),
                              children: !hasEntry
                                  ? [
                                      sectionTitle('赛程'),
                                      ..._scheduleTab(),
                                      sectionTitle('球队资讯'),
                                      ..._newsTab(),
                                    ]
                                  : switch (_tab) {
                                      0 => _newsTab(),
                                      1 => _scheduleTab(),
                                      2 => _playersTab(),
                                      3 => _statsTab(),
                                      4 => _salaryTab(),
                                      _ => _historyTab(),
                                    },
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }
}

class ImagePage extends StatelessWidget {
  final String url;
  const ImagePage(this.url, {super.key});
  @override
  Widget build(BuildContext context) {
    return SwipeBack(
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: const Text('图片'),
          actions: [
            IconButton(
              icon: const Icon(Icons.copy),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: url));
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('图片链接已复制')));
                }
              },
            ),
          ],
        ),
        body: Center(
          child: InteractiveViewer(
            minScale: 0.5,
            maxScale: 5,
            child: Image(image: NetImageProvider(url), fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }
}

// ---------- 搜索 ----------
class SearchPage extends StatefulWidget {
  final String initialQuery;
  const SearchPage({super.key, this.initialQuery = ''});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  List<Post> _results = [];
  List<String> _hot = [];
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _page = 1;
  String _last = '';
  bool _searched = false;
  Object? _error;
  @override
  void initState() {
    super.initState();
    HupuApi.hotSearches().then((h) {
      if (mounted) setState(() => _hot = h);
    }).catchError((_) {});
    if (widget.initialQuery.isNotEmpty) {
      _ctrl.text = widget.initialQuery;
      _search(widget.initialQuery);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged(String q) {
    _debounce?.cancel();
    // 搜索防抖 400ms
    _debounce = Timer(const Duration(milliseconds: 400), () => _search(q));
  }

  Future<void> _search(String q) async {
    q = q.trim();
    if (q.isEmpty || q == _last) return;
    _last = q;
    setState(() {
      _loading = true;
      _searched = true;
      _error = null;
    });
    final history = List<String>.from(Store.data['searchHistory'] ?? []);
    history.remove(q);
    history.insert(0, q);
    Store.data['searchHistory'] = history.take(20).toList();
    Store.save();
    try {
      final r = await HupuApi.search(q);
      if (mounted) {
        setState(() {
          _results = r;
          _page = 1;
          _hasMore = r.length >= 6;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e;
          _results = [];
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _last.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final r = await HupuApi.search(_last, page: _page + 1);
      if (!mounted) return;
      final seen = _results.map((e) => e.tid).toSet();
      setState(() {
        _results = [..._results, ...r.where((e) => seen.add(e.tid))];
        _page++;
        _hasMore = r.length >= 6;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final history = List<String>.from(Store.data['searchHistory'] ?? []);
    return PopScope(
      // 搜索出结果后按返回：先回搜索首页（历史/热门），再按才回上一界面
      canPop: !_searched,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _ctrl.clear();
        _debounce?.cancel();
        setState(() {
          _results = [];
          _last = '';
          _searched = false;
          _error = null;
        });
      },
      child: Scaffold(
        appBar: topBar(context, '搜索'),
        body: Column(
          children: [
            Container(
              color: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF050505)
                  : Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: '搜索帖子、专区、球队',
                        hintStyle: const TextStyle(
                          fontSize: 14,
                          color: Color(0xFF9AA0A8),
                        ),
                        prefixIcon: const Icon(
                          Icons.search,
                          size: 20,
                          color: Color(0xFF9AA0A8),
                        ),
                        suffixIcon: _ctrl.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(
                                  Icons.cancel,
                                  size: 18,
                                  color: Color(0xFFC3C7CE),
                                ),
                                onPressed: () {
                                  _ctrl.clear();
                                  _debounce?.cancel();
                                  setState(() {
                                    _results = [];
                                    _last = '';
                                    _searched = false;
                                    _error = null;
                                  });
                                },
                              ),
                        filled: true,
                        fillColor:
                            Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFF1E1E22)
                                : const Color(0xFFF4F5F7),
                        isDense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(20),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onChanged: (q) {
                        setState(() {});
                        _onChanged(q);
                      },
                      onSubmitted: _search,
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(kRed),
                      textStyle: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    onPressed: () {
                      _last = '';
                      _search(_ctrl.text);
                    },
                    child: const Text('搜索'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? skeletonList()
                  : _error != null
                      ? errorRetry(_error!, () {
                          _last = '';
                          _search(_ctrl.text);
                        })
                      : _searched && _results.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.search_off_outlined,
                                      size: 42, color: Color(0xFFB8BCC4)),
                                  const SizedBox(height: 10),
                                  Text('没有找到「$_last」相关帖子',
                                      style: const TextStyle(
                                          color: Color(0xFF8A8F98))),
                                ],
                              ),
                            )
                          : _results.isNotEmpty
                              ? NotificationListener<ScrollNotification>(
                                  onNotification: (n) {
                                    if (n.metrics.pixels >
                                        n.metrics.maxScrollExtent - 600) {
                                      _loadMore();
                                    }
                                    return false;
                                  },
                                  child: postFeed(
                                    _results,
                                    footer: Padding(
                                      padding: const EdgeInsets.all(20),
                                      child: Center(
                                        child: _loadingMore
                                            ? const CircularProgressIndicator()
                                            : Text(
                                                _hasMore ? '上滑加载更多' : '没有更多了'),
                                      ),
                                    ),
                                  ),
                                )
                              : ListView(
                                  padding: const EdgeInsets.all(16),
                                  children: [
                                    if (history.isNotEmpty) ...[
                                      Row(
                                        children: [
                                          const Expanded(
                                            child: Text(
                                              '搜索历史',
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.delete_outline,
                                              size: 19,
                                              color: Color(0xFF9AA0A8),
                                            ),
                                            tooltip: '清空历史',
                                            onPressed: () {
                                              Store.data['searchHistory'] = [];
                                              Store.save();
                                              setState(() {});
                                            },
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 8,
                                        children: [
                                          for (final h in history)
                                            ActionChip(
                                              label: Text(h),
                                              onPressed: () {
                                                _ctrl.text = h;
                                                _last = '';
                                                _search(h);
                                              },
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 20),
                                    ],
                                    Row(
                                      children: [
                                        Container(
                                          width: 3.5,
                                          height: 16,
                                          decoration: BoxDecoration(
                                            color: const Color(kRed),
                                            borderRadius:
                                                BorderRadius.circular(2),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        const Text(
                                          '热门搜索',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Card(
                                      margin: EdgeInsets.zero,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 14, vertical: 6),
                                        child: Column(
                                          children: [
                                            for (var r = 0;
                                                r * 2 < _hot.length;
                                                r++)
                                              Row(
                                                children: [
                                                  for (var c = 0; c < 2; c++)
                                                    Expanded(
                                                      child:
                                                          r * 2 + c <
                                                                  _hot.length
                                                              ? InkWell(
                                                                  onTap: () {
                                                                    final q = _hot[
                                                                        r * 2 +
                                                                            c];
                                                                    _ctrl.text =
                                                                        q;
                                                                    _last = '';
                                                                    _search(q);
                                                                  },
                                                                  child:
                                                                      Padding(
                                                                    padding: const EdgeInsets
                                                                        .symmetric(
                                                                        vertical:
                                                                            11),
                                                                    child: Row(
                                                                      children: [
                                                                        SizedBox(
                                                                          width:
                                                                              20,
                                                                          child:
                                                                              Text(
                                                                            '${r * 2 + c + 1}',
                                                                            style:
                                                                                TextStyle(
                                                                              fontSize: 14,
                                                                              fontWeight: FontWeight.w800,
                                                                              color: r * 2 + c < 3 ? const Color(kRed) : const Color(0xFF8A9099),
                                                                            ),
                                                                          ),
                                                                        ),
                                                                        Expanded(
                                                                          child:
                                                                              Text(
                                                                            _hot[r * 2 +
                                                                                c],
                                                                            maxLines:
                                                                                1,
                                                                            overflow:
                                                                                TextOverflow.ellipsis,
                                                                            style:
                                                                                const TextStyle(fontSize: 14.5),
                                                                          ),
                                                                        ),
                                                                        if (r * 2 +
                                                                                c <
                                                                            3)
                                                                          officialBadge(
                                                                              '热'),
                                                                        const SizedBox(
                                                                            width:
                                                                                8),
                                                                      ],
                                                                    ),
                                                                  ),
                                                                )
                                                              : const SizedBox
                                                                  .shrink(),
                                                    ),
                                                ],
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- 帖子详情 ----------
class PostPage extends StatefulWidget {
  final Post post;
  const PostPage(this.post, {super.key});
  @override
  State<PostPage> createState() => _PostPageState();
}

class _PostPageState extends State<PostPage> {
  Map<String, dynamic>? _detail;
  Object? _error;
  bool _hotSort = true;
  List<Map<String, String>> _comments = [];
  int _commentPage = 1;
  bool _hasMoreComments = false;
  bool _loadingMore = false;
  final Map<String, List<Map<String, String>>> _subReplies = {};
  final Set<String> _expanded = {};
  final Set<String> _liked = {};
  final _replyCtrl = TextEditingController();
  final _replyFocus = FocusNode();
  Map<String, String>? _replyTarget;
  bool _sending = false;
  bool _postLiked = false;
  bool _liking = false;
  String _fid = '';
  String _topicId = '';
  // 回复栏上滑隐藏、停下显现（与悬浮底栏同一套逻辑）
  final _barVisible = ValueNotifier<bool>(true);
  Timer? _barTimer;
  final _postScroll = ScrollController();
  final _commentsKey = GlobalKey();

  bool get _barPinned =>
      _replyFocus.hasFocus ||
      _replyCtrl.text.trim().isNotEmpty ||
      _replyTarget != null;

  void _showBar() {
    _barTimer?.cancel();
    _barVisible.value = true;
  }

  @override
  void initState() {
    super.initState();
    recordHistory(widget.post);
    _replyFocus.addListener(() {
      if (_replyFocus.hasFocus) _showBar();
    });
    _load();
  }

  @override
  void dispose() {
    _barTimer?.cancel();
    _barVisible.dispose();
    _postScroll.dispose();
    _replyFocus.dispose();
    _replyCtrl.dispose();
    super.dispose();
  }

  /// 评论数按钮：跳转到评论区（不是聚焦回复框）。
  /// 评论区标题在长列表里可能还没建出来（懒构建），先回顶部再
  /// 快速向下滚动寻找锚点，找到后精确对齐到「全部评论」。
  Future<void> _jumpToComments() async {
    _showBar();
    _replyFocus.unfocus();
    bool align(bool animate) {
      final ctx = _commentsKey.currentContext;
      if (ctx == null) return false;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0,
        duration: animate ? const Duration(milliseconds: 350) : Duration.zero,
        curve: Curves.easeOutCubic,
      );
      return true;
    }

    if (align(true) || !_postScroll.hasClients) return;
    _postScroll.jumpTo(0);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || align(true)) return;
    final max = _postScroll.position.maxScrollExtent;
    if (max <= 0) return;
    unawaited(
      _postScroll.animateTo(
        max,
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeInOutCubic,
      ),
    );
    for (var n = 0; n < 80; n++) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
      if (!mounted) return;
      if (_commentsKey.currentContext != null) {
        _postScroll.jumpTo(_postScroll.offset);
        align(true);
        _showBar();
        return;
      }
      if (_postScroll.offset >= _postScroll.position.maxScrollExtent - 1) {
        break;
      }
    }
    _showBar();
  }

  Future<void> _togglePostLike() async {
    if (_liking) return;
    if (!ExtraApi.loggedIn) {
      snack(context, '请先登录');
      return;
    }
    setState(() => _liking = true);
    try {
      await ExtraApi.recommendThread(widget.post.tid, _fid, !_postLiked);
      if (!mounted) return;
      setState(() {
        _postLiked = !_postLiked;
        _liking = false;
      });
      snack(context, _postLiked ? '已点赞' : '已取消点赞');
    } catch (e) {
      if (mounted) {
        setState(() => _liking = false);
        snack(context, '点赞失败：$e');
      }
    }
  }

  Future<void> _sharePost() async {
    final title =
        s(_detail?['title']).isEmpty ? widget.post.title : s(_detail?['title']);
    await Clipboard.setData(
      ClipboardData(
        text: '$title\nhttps://bbs.hupu.com/${widget.post.tid}.html',
      ),
    );
    if (mounted) snack(context, '链接已复制，可粘贴分享');
  }

  Future<void> _load() async {
    try {
      final d = await HupuApi.postDetail(widget.post.tid);
      if (!mounted) return;
      final seen = <String>{};
      final comments = <Map<String, String>>[
        ...(d['light'] as List).cast<Map<String, String>>(),
        ...(d['replies'] as List).cast<Map<String, String>>(),
      ].where((c) => seen.add(c['pid'] ?? '')).toList();
      setState(() {
        _detail = d;
        _comments = comments;
        _commentPage = 1;
        _hasMoreComments = comments.length >= 10;
      });
      for (final img in (d['images'] as List).take(10)) {
        precacheImage(NetImageProvider(img as String), context)
            .catchError((_) {});
      }
      // 桌面版 meta（fid/topicId）供回复/点亮
      final (fid, topicId) = await ExtraApi.postMeta(widget.post.tid);
      if (mounted) {
        setState(() {
          _fid = fid;
          _topicId = topicId;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _loadMoreComments() async {
    if (_loadingMore || !_hasMoreComments) return;
    setState(() => _loadingMore = true);
    try {
      final (page, hasMore) = await ExtraApi.replyList(
        widget.post.tid,
        page: _commentPage + 1,
      );
      if (!mounted) return;
      final seen = _comments.map((c) => c['pid']).toSet();
      final more = page.where((c) => seen.add(c['pid'])).toList();
      setState(() {
        _comments = [..._comments, ...more];
        _hasMoreComments = hasMore && more.isNotEmpty;
        _commentPage++;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingMore = false;
          _hasMoreComments = false;
        });
      }
    }
  }

  Future<void> _toggleSub(Map<String, String> comment) async {
    final pid = comment['pid'] ?? '';
    if (pid.isEmpty) return;
    if (_expanded.contains(pid)) {
      setState(() => _expanded.remove(pid));
      return;
    }
    setState(() => _expanded.add(pid));
    if (_subReplies.containsKey(pid)) return;
    try {
      final subs = await ExtraApi.subReplies(widget.post.tid, pid);
      if (mounted) setState(() => _subReplies[pid] = subs);
    } catch (_) {
      if (mounted) setState(() => _subReplies[pid] = []);
    }
  }

  Future<void> _toggleLike(Map<String, String> comment) async {
    if (!ExtraApi.loggedIn) {
      snack(context, '请先登录');
      return;
    }
    final pid = comment['pid'] ?? '';
    final on = !_liked.contains(pid);
    try {
      await ExtraApi.lightReply(
        widget.post.tid,
        pid,
        comment['uid'] ?? '',
        _fid,
        on,
      );
      if (!mounted) return;
      setState(() {
        if (on) {
          _liked.add(pid);
        } else {
          _liked.remove(pid);
        }
      });
    } catch (e) {
      if (mounted) snack(context, '点亮失败：$e');
    }
  }

  Future<void> _sendReply() async {
    final content = _replyCtrl.text.trim();
    if (content.isEmpty || _sending) return;
    if (!ExtraApi.loggedIn) {
      snack(context, '请先登录');
      return;
    }
    setState(() => _sending = true);
    final signature = s(Store.data['signature']);
    final full = signature.isEmpty ? content : '$content\n$signature';
    try {
      await ExtraApi.createReply(
        widget.post.tid,
        _fid,
        _topicId,
        _replyTarget?['pid'] ?? '0',
        full,
      );
      if (!mounted) return;
      _replyCtrl.clear();
      setState(() {
        _replyTarget = null;
        _sending = false;
      });
      snack(context, '回复已发布');
      // 合并新楼层，不丢已加载分页
      final d = await HupuApi.postDetail(widget.post.tid);
      if (!mounted) return;
      final seen = _comments.map((c) => c['pid']).toSet();
      final fresh = <Map<String, String>>[
        ...(d['light'] as List).cast<Map<String, String>>(),
        ...(d['replies'] as List).cast<Map<String, String>>(),
      ].where((c) => seen.add(c['pid'])).toList();
      setState(() {
        _detail = d;
        _comments = [..._comments, ...fresh];
      });
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        snack(context, '回复失败，草稿已保留：$e');
      }
    }
  }

  bool get _faved => (Store.data['favorites'] as List? ?? []).any(
        (e) => s(m(e)['tid']) == widget.post.tid,
      );

  void _toggleFav() {
    final list = List.of(Store.data['favorites'] as List? ?? []);
    if (_faved) {
      list.removeWhere((e) => s(m(e)['tid']) == widget.post.tid);
    } else {
      list.add({
        'tid': widget.post.tid,
        'title': widget.post.title,
        'img': widget.post.img,
        'group': '未分组',
      });
    }
    Store.data['favorites'] = list;
    Store.save();
    setState(() {});
  }

  Widget _commentCard(Map<String, String> c, {bool sub = false}) {
    final pid = c['pid'] ?? '';
    final replyCount = i(c['replies']);
    final expanded = _expanded.contains(pid);
    final subs = _subReplies[pid] ?? [];
    return Card(
      margin: sub
          ? const EdgeInsets.fromLTRB(44, 2, 12, 2)
          : const EdgeInsets.fromLTRB(12, 4, 12, 4),
      color: sub
          ? Theme.of(context)
              .colorScheme
              .surfaceContainerHighest
              .withValues(alpha: .45)
          : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                GestureDetector(
                  onTap: (c['uid'] ?? '').isEmpty
                      ? null
                      : () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => UserPage(
                                c['uid']!,
                                name: c['user']!,
                                avatar: c['avatar']!,
                              ),
                            ),
                          ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 14,
                        backgroundImage: (c['avatar'] ?? '').isEmpty
                            ? null
                            : NetImageProvider(c['avatar']!),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        c['user'] ?? '',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (c['isAuthor'] == '1') ...[
                        const SizedBox(width: 6),
                        officialBadge('楼主'),
                      ],
                    ],
                  ),
                ),
                const Spacer(),
                Text(
                  c['time'] ?? '',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF868D96),
                  ),
                ),
              ],
            ),
            if ((c['quoteContent'] ?? '').isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHighest
                      .withValues(alpha: .6),
                  borderRadius: BorderRadius.circular(6),
                  border: const Border(
                    left: BorderSide(color: Color(kRed), width: 3),
                  ),
                ),
                child: Text(
                  '${(c['quoteUser'] ?? '').isEmpty ? '' : '@${c['quoteUser']}：'}${c['quoteContent']}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF868D96),
                    height: 1.45,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            if ((c['content'] ?? '').isNotEmpty)
              SelectableText(
                c['content'] ?? '',
                style: const TextStyle(fontSize: 15, height: 1.55),
              ),
            for (final img
                in (c['images'] ?? '').split('|').where((x) => x.isNotEmpty))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: GestureDetector(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => ImagePage(img)),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: netImg(img),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                InkWell(
                  onTap: () => _toggleLike(c),
                  child: Row(
                    children: [
                      Icon(
                        _liked.contains(pid)
                            ? Icons.thumb_up
                            : Icons.thumb_up_outlined,
                        size: 15,
                        color: const Color(kRed),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '亮了 ${c['lights'] ?? '0'}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(kRed),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 18),
                InkWell(
                  onTap: () {
                    setState(() => _replyTarget = c);
                    _showBar();
                    _replyFocus.requestFocus();
                  },
                  child: const Row(
                    children: [
                      Icon(
                        Icons.mode_comment_outlined,
                        size: 15,
                        color: Color(0xFF868D96),
                      ),
                      SizedBox(width: 4),
                      Text(
                        '回复',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF868D96),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!sub && replyCount > 0) ...[
                  const SizedBox(width: 18),
                  InkWell(
                    onTap: () => _toggleSub(c),
                    child: Row(
                      children: [
                        Text(
                          expanded ? '收起回复' : '展开 $replyCount 条回复',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(kRed),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Icon(
                          expanded ? Icons.expand_less : Icons.expand_more,
                          size: 15,
                          color: const Color(kRed),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
            if (!sub && expanded) ...[
              const SizedBox(height: 8),
              if (!_subReplies.containsKey(pid))
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(8),
                    child: CircularProgressIndicator(),
                  ),
                )
              else if (subs.isEmpty)
                const Text(
                  '暂无楼中楼回复',
                  style: TextStyle(fontSize: 12, color: Color(0xFF868D96)),
                )
              else
                ...subs.map((x) => _commentCard(x, sub: true)),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    var replies = [..._comments];
    if (_hotSort) {
      replies.sort((a, b) => i(b['lights']).compareTo(i(a['lights'])));
    } else {
      replies = replies.reversed.toList();
    }
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(context, '帖子'),
        extendBody: true,
        body: wideCenter(
            d == null
                ? (_error != null ? errorRetry(_error!, _load) : skeletonList())
                : RefreshIndicator(
                    onRefresh: _load,
                    color: const Color(kRed),
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (n) {
                        if (n.metrics.pixels >
                            n.metrics.maxScrollExtent - 600) {
                          _loadMoreComments();
                        }
                        // 回复栏上滑隐藏、下滑恢复，滑动停下再次出现；
                        // 输入中/已输入/回复某楼时钉住不藏。
                        if (n.metrics.axis == Axis.vertical) {
                          if (n is UserScrollNotification) {
                            if (n.direction == ScrollDirection.reverse &&
                                !_barPinned) {
                              _barVisible.value = false;
                            } else if (n.direction == ScrollDirection.forward) {
                              _barVisible.value = true;
                            }
                          }
                          _barTimer?.cancel();
                          _barTimer = Timer(
                            const Duration(milliseconds: 800),
                            () => _barVisible.value = true,
                          );
                        }
                        return false;
                      },
                      child: ListView(
                        controller: _postScroll,
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        padding: const EdgeInsets.only(bottom: 112),
                        children: [
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    s(d['title']).isEmpty
                                        ? widget.post.title
                                        : s(d['title']),
                                    style: const TextStyle(
                                      fontSize: 20,
                                      height: 1.35,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      GestureDetector(
                                        onTap: s(d['authorUid']).isEmpty
                                            ? null
                                            : () => Navigator.push(
                                                  context,
                                                  MaterialPageRoute(
                                                    builder: (_) => UserPage(
                                                      s(d['authorUid']),
                                                      name: s(d['author']),
                                                      avatar: s(d['avatar']),
                                                    ),
                                                  ),
                                                ),
                                        child: Row(
                                          children: [
                                            CircleAvatar(
                                              radius: 16,
                                              backgroundImage:
                                                  s(d['avatar']).isEmpty
                                                      ? null
                                                      : NetImageProvider(
                                                          s(d['avatar'])),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              s(d['author']),
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        s(d['time']),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF868D96),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 14),
                                  SelectableText(
                                    s(d['content']),
                                    style: const TextStyle(
                                      fontSize: 16,
                                      height: 1.65,
                                    ),
                                  ),
                                  for (final img in (d['images'] as List))
                                    Padding(
                                      padding: const EdgeInsets.only(top: 12),
                                      child: GestureDetector(
                                        onTap: () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) =>
                                                ImagePage(img as String),
                                          ),
                                        ),
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          child: netImg(img as String),
                                        ),
                                      ),
                                    ),
                                  for (final link in (d['links'] as List))
                                    Padding(
                                      padding: const EdgeInsets.only(top: 10),
                                      child: Card(
                                        margin: EdgeInsets.zero,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .surfaceContainerHighest,
                                        child: ListTile(
                                          leading: const Icon(Icons.link),
                                          title: Text(
                                            link as String,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          subtitle: Text(
                                            Uri.tryParse(link)?.host ?? '',
                                          ),
                                          onTap: () async {
                                            await Clipboard.setData(
                                              ClipboardData(text: link),
                                            );
                                            if (context.mounted) {
                                              snack(context, '链接已复制');
                                            }
                                          },
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          Padding(
                            key: _commentsKey,
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                            child: Row(
                              children: [
                                const Text(
                                  '全部评论',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                                const Spacer(),
                                SegmentedButton<bool>(
                                  segments: const [
                                    ButtonSegment(
                                        value: true, label: Text('最热')),
                                    ButtonSegment(
                                        value: false, label: Text('最新')),
                                  ],
                                  selected: {_hotSort},
                                  onSelectionChanged: (v) =>
                                      setState(() => _hotSort = v.first),
                                ),
                              ],
                            ),
                          ),
                          ...replies.map((c) => _commentCard(c)),
                          Padding(
                            padding: const EdgeInsets.all(20),
                            child: Center(
                              child: _loadingMore
                                  ? const CircularProgressIndicator()
                                  : Text(_hasMoreComments
                                      ? '上滑加载更多评论'
                                      : '没有更多评论了'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
            maxWidth: 980),
        bottomNavigationBar: _replyBar(),
      ),
    );
  }

  Widget _barAction(
    IconData icon,
    String label,
    VoidCallback onTap, {
    bool active = false,
  }) {
    final color =
        active ? const Color(kRed) : Theme.of(context).colorScheme.onSurface;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 23, color: color),
            const SizedBox(height: 1),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.1,
                color: color,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 悬浮玻璃回复栏：与悬浮底栏同款磨砂/液态玻璃（跟随设置），
  /// 写评胶囊 + 评论/点赞/收藏/分享，上滑隐藏、停下显现。
  Widget _replyBar() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ValueListenableBuilder<bool>(
      valueListenable: _barVisible,
      builder: (_, visible, child) => AnimatedSlide(
        offset: visible ? Offset.zero : const Offset(0, 1.7),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 240),
          child: IgnorePointer(ignoring: !visible, child: child),
        ),
      ),
      child: ValueListenableBuilder<String>(
        valueListenable: bottomStyle,
        builder: (_, style, __) => SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: style == 'liquid' ? 28 : 18,
                  sigmaY: style == 'liquid' ? 28 : 18,
                ),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                  decoration: BoxDecoration(
                    color: style == 'liquid'
                        ? null
                        : (dark ? Colors.black : Colors.white).withValues(
                            alpha: 0.82,
                          ),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(
                      color: Colors.white.withValues(
                        alpha: style == 'liquid' ? 0.65 : 0.35,
                      ),
                      width: style == 'liquid' ? 1.2 : 1,
                    ),
                    gradient: style == 'liquid'
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Colors.white.withValues(alpha: 0.35),
                              Colors.white.withValues(alpha: 0.05),
                              const Color(kRed).withValues(alpha: 0.08),
                            ],
                          )
                        : null,
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black26,
                        blurRadius: 16,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_replyTarget != null)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '回复 @${_replyTarget!['user']}：${_replyTarget!['content']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF868D96),
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, size: 16),
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  setState(() => _replyTarget = null),
                            ),
                          ],
                        ),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _replyCtrl,
                        builder: (_, value, __) {
                          final typing = value.text.trim().isNotEmpty ||
                              _replyTarget != null;
                          return Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _replyCtrl,
                                  focusNode: _replyFocus,
                                  minLines: 1,
                                  maxLines: 4,
                                  decoration: InputDecoration(
                                    hintText: _replyTarget == null
                                        ? '写评…'
                                        : '回复 @${_replyTarget!['user']}…',
                                    prefixIcon: const Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                    ),
                                    prefixIconConstraints: const BoxConstraints(
                                      minWidth: 36,
                                      minHeight: 0,
                                    ),
                                    isDense: true,
                                    filled: true,
                                    fillColor: dark
                                        ? Colors.white.withValues(alpha: 0.12)
                                        : Colors.white.withValues(alpha: 0.75),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 11,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(999),
                                      borderSide: BorderSide.none,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              if (typing) ...[
                                IconButton(
                                  icon: const Icon(
                                    Icons.emoji_emotions_outlined,
                                  ),
                                  tooltip: '虎扑表情',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () =>
                                      showEmojiPicker(context, _replyCtrl),
                                ),
                                FilledButton(
                                  onPressed: _sending ? null : _sendReply,
                                  child: Text(_sending ? '发送中' : '发送'),
                                ),
                              ] else ...[
                                _barAction(
                                  Icons.chat_bubble_outline,
                                  '${widget.post.replies > 0 ? widget.post.replies : _comments.length}',
                                  _jumpToComments,
                                ),
                                _barAction(
                                  _postLiked
                                      ? Icons.thumb_up
                                      : Icons.thumb_up_outlined,
                                  '${widget.post.recommend + (_postLiked ? 1 : 0)}',
                                  _togglePostLike,
                                  active: _postLiked,
                                ),
                                _barAction(
                                  _faved ? Icons.star : Icons.star_border,
                                  '收藏',
                                  () {
                                    _toggleFav();
                                    snack(
                                      context,
                                      _faved ? '已收藏' : '已取消收藏',
                                    );
                                  },
                                  active: _faved,
                                ),
                                _barAction(
                                  Icons.share_outlined,
                                  '分享',
                                  _sharePost,
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------- 我的（个人中心分割 + 收藏分组） ----------
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  String _group = '全部';
  Map<String, String> _profile = {};

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    if (!ExtraApi.loggedIn) return;
    try {
      final profile = await ExtraApi.myProfile();
      accountProfile.value = profile;
      if (mounted) setState(() => _profile = profile);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final favs =
        (Store.data['favorites'] as List? ?? []).map((e) => m(e)).toList();
    final groups = <String>{
      '全部',
      '未分组',
      ...favs.map((f) => s(f['group']).isEmpty ? '未分组' : s(f['group'])),
      ...List<String>.from(Store.data['favGroups'] ?? []),
    }.toList();
    final shown = _group == '全部'
        ? favs
        : favs
            .where(
              (f) => (s(f['group']).isEmpty ? '未分组' : s(f['group'])) == _group,
            )
            .toList();
    final loggedIn = ExtraApi.loggedIn;
    return Scaffold(
      appBar: topBar(context, '我的'),
      body: wideCenter(
          ListView(
            physics: const BouncingScrollPhysics(),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 30,
                        backgroundColor: const Color(kRed),
                        backgroundImage: (_profile['avatar'] ?? '').isEmpty
                            ? null
                            : NetImageProvider(_profile['avatar']!),
                        child: (_profile['avatar'] ?? '').isEmpty
                            ? const Icon(
                                Icons.person,
                                color: Colors.white,
                                size: 32,
                              )
                            : null,
                      ),
                      const SizedBox(width: 14),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            loggedIn
                                ? ((_profile['name'] ?? '').isEmpty
                                    ? '已登录'
                                    : _profile['name']!)
                                : '未登录',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            loggedIn
                                ? [
                                    _profile['level'] ?? '',
                                    if ((_profile['follow'] ?? '').isNotEmpty)
                                      '关注 ${_profile['follow']}',
                                    if ((_profile['fans'] ?? '').isNotEmpty)
                                      '粉丝 ${_profile['fans']}',
                                    if ((_profile['posts'] ?? '').isNotEmpty)
                                      '发帖 ${_profile['posts']}',
                                  ].where((x) => x.isNotEmpty).join(' · ')
                                : 'HupuHub · 无广告',
                            style: const TextStyle(color: Color(0xFF868D96)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: ValueListenableBuilder<int>(
                        valueListenable: unread,
                        builder: (_, v, __) => Badge(
                          isLabelVisible: v > 0,
                          label: Text(v > 99 ? '99+' : '$v'),
                          child: const Icon(
                            Icons.notifications_outlined,
                            color: Color(kRed),
                          ),
                        ),
                      ),
                      title: const Text('消息中心'),
                      subtitle: const Text('回复 / @我 / 点亮'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const MessagesPage()),
                      ),
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: const Icon(Icons.history, color: Color(kRed)),
                      title: const Text('浏览历史'),
                      subtitle: Text(
                        '${(Store.data[historyKey()] as List? ?? []).length} 条',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const HistoryPage()),
                        );
                        if (mounted) setState(() {});
                      },
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading:
                          const Icon(Icons.edit_outlined, color: Color(kRed)),
                      title: const Text('发帖'),
                      subtitle: const Text('选择专区发布文字/图片帖'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const NewPostPage()),
                      ),
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: const Icon(
                        Icons.leaderboard_outlined,
                        color: Color(kRed),
                      ),
                      title: const Text('联赛榜单'),
                      subtitle: const Text('积分榜 / 战绩榜 / 球员榜'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const StandingsPage()),
                      ),
                    ),
                    if (!loggedIn) ...[
                      const Divider(height: 1, indent: 56),
                      ListTile(
                        leading: const Icon(Icons.login, color: Color(kRed)),
                        title: const Text('网页登录'),
                        subtitle: const Text('虎扑账号扫码/密码登录'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          final ok = await doWebLogin(context);
                          if (ok && mounted) {
                            setState(() {});
                            _loadProfile();
                          }
                        },
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                child: Row(
                  children: [
                    const Text(
                      '我的收藏',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('新建分组'),
                      onPressed: () async {
                        final ctrl = TextEditingController();
                        final name = await showDialog<String>(
                          context: context,
                          builder: (_) => AlertDialog(
                            title: const Text('新建分组'),
                            content: TextField(controller: ctrl),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('取消'),
                              ),
                              FilledButton(
                                onPressed: () =>
                                    Navigator.pop(context, ctrl.text.trim()),
                                child: const Text('确定'),
                              ),
                            ],
                          ),
                        );
                        if (name != null && name.isNotEmpty) {
                          final g = List<String>.from(
                            Store.data['favGroups'] ?? [],
                          );
                          if (!g.contains(name)) g.add(name);
                          Store.data['favGroups'] = g;
                          Store.save();
                          setState(() {});
                        }
                      },
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 42,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    for (final g in groups)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(g),
                          selected: _group == g,
                          onSelected: (_) => setState(() => _group = g),
                        ),
                      ),
                  ],
                ),
              ),
              if (shown.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: Text('暂无收藏，帖子页点星标收藏')),
                )
              else
                ...shown.map(
                  (f) => PostCard(
                      Post(s(f['tid']), s(f['title']), img: s(f['img']))),
                ),
            ],
          ),
          maxWidth: 880),
    );
  }
}

// ---------- 设置 ----------
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _cookieCtrl = TextEditingController(text: HupuApi.cookie);
  final _signCtrl = TextEditingController(
    text: s(Store.data['signature']),
  ); // 默认空
  @override
  void dispose() {
    _cookieCtrl.dispose();
    _signCtrl.dispose();
    super.dispose();
  }

  Widget _section(String title, List<Widget> children) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
            child: Row(
              children: [
                Container(width: 3, height: 15, color: const Color(kRed)),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
              ],
            ),
          ),
          Card(child: Column(children: children)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final cacheMB =
        (PaintingBinding.instance.imageCache.currentSizeBytes / 1048576)
            .toStringAsFixed(1);
    return Scaffold(
      appBar: topBar(context, '设置'),
      body: wideCenter(
          ListView(
            physics: const BouncingScrollPhysics(),
            children: [
              _section('外观', [
                ListTile(
                  title: const Text('深色模式'),
                  trailing: SegmentedButton<ThemeMode>(
                    segments: const [
                      ButtonSegment(value: ThemeMode.system, label: Text('跟随')),
                      ButtonSegment(value: ThemeMode.light, label: Text('浅色')),
                      ButtonSegment(value: ThemeMode.dark, label: Text('深色')),
                    ],
                    selected: {themeMode.value},
                    onSelectionChanged: (v) =>
                        setState(() => themeMode.value = v.first),
                  ),
                ),
                ListTile(
                  title: const Text('字体大小'),
                  trailing: SegmentedButton<double>(
                    segments: const [
                      ButtonSegment(value: 0.9, label: Text('小')),
                      ButtonSegment(value: 1.0, label: Text('标准')),
                      ButtonSegment(value: 1.15, label: Text('大')),
                    ],
                    selected: {fontScale.value},
                    onSelectionChanged: (v) =>
                        setState(() => fontScale.value = v.first),
                  ),
                ),
              ]),
              _section('显示模式', [
                ListTile(
                  title: const Text('横竖屏'),
                  subtitle: const Text('自动：窗口宽度低于 760 自动竖屏；也可强制横屏/竖屏'),
                  trailing: SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'auto', label: Text('自动')),
                      ButtonSegment(value: 'landscape', label: Text('横屏')),
                      ButtonSegment(value: 'portrait', label: Text('竖屏')),
                    ],
                    selected: {displayMode.value},
                    onSelectionChanged: (v) => setState(() {
                      displayMode.value = v.first;
                      Store.data['displayMode'] = v.first;
                      Store.save();
                    }),
                  ),
                ),
              ]),
              _section('底栏样式', [
                ListTile(
                  title: const Text('底栏玻璃'),
                  subtitle: const Text('磨砂玻璃 / 液态玻璃，本地保存'),
                  trailing: SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'frosted', label: Text('磨砂')),
                      ButtonSegment(value: 'liquid', label: Text('液态')),
                    ],
                    selected: {bottomStyle.value},
                    onSelectionChanged: (v) => setState(() {
                      bottomStyle.value = v.first;
                      Store.data['bottomStyle'] = v.first;
                      Store.save();
                    }),
                  ),
                ),
              ]),
              _section('存储', [
                ListTile(
                  title: const Text('图片缓存'),
                  subtitle: Text('当前 $cacheMB MB / 上限 256 MB'),
                  trailing: TextButton(
                    child: const Text('清理'),
                    onPressed: () {
                      PaintingBinding.instance.imageCache.clear();
                      PaintingBinding.instance.imageCache.clearLiveImages();
                      setState(() {});
                    },
                  ),
                ),
              ]),
              _section('隐私', [
                for (final (key, label) in [
                  ('privacy_home', '主页可见'),
                  ('privacy_posts', '帖子回复可见'),
                  ('privacy_follow', '关注粉丝可见'),
                  ('privacy_stealth', '隐身模式'),
                ])
                  SwitchListTile(
                    title: Text(label),
                    subtitle: const Text('本地保存'),
                    value: Store.data[key] == true,
                    onChanged: (v) => setState(() {
                      Store.data[key] = v;
                      Store.save();
                    }),
                  ),
              ]),
              _section('回复签名', [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: [
                      TextField(
                        controller: _signCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          hintText: '默认空，可自定义',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton(
                          child: const Text('保存签名'),
                          onPressed: () {
                            Store.data['signature'] = _signCtrl.text;
                            Store.save();
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ]),
              _section('登录', [
                ListTile(
                  leading: const Icon(Icons.login, color: Color(kRed)),
                  title: Text(ExtraApi.loggedIn ? '已登录（重新网页登录）' : '网页登录'),
                  subtitle: const Text('虎扑账号扫码/密码登录，自动抓取登录态'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final ok = await doWebLogin(context);
                    if (ok && mounted) {
                      _cookieCtrl.text = HupuApi.cookie;
                      setState(() {});
                    }
                  },
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: [
                      TextField(
                        controller: _cookieCtrl,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          hintText: '粘贴虎扑 Cookie（含 u=）',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            child: const Text('退出登录'),
                            onPressed: () => setState(() {
                              HupuApi.cookie = '';
                              _cookieCtrl.clear();
                              Store.data['cookie'] = '';
                              Store.save();
                              unread.value = 0;
                            }),
                          ),
                          FilledButton(
                            child: const Text('保存 Cookie'),
                            onPressed: () {
                              HupuApi.cookie = _cookieCtrl.text.trim();
                              Store.data['cookie'] = HupuApi.cookie;
                              Store.save();
                              setState(() {});
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ]),
              _section('关于', [
                ListTile(
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child:
                        Image.asset('assets/icon.png', width: 40, height: 40),
                  ),
                  title: const Text('HupuHub'),
                  subtitle: const Text(
                    '简约、精致、无广告的虎扑第三方客户端\nhttps://github.com/pidanmax/HupuHub',
                  ),
                  trailing: Text('v${Store.version}'),
                ),
              ]),
              const SizedBox(height: 24),
            ],
          ),
          maxWidth: 880),
    );
  }
}

// ---------- 网页登录 ----------
Future<bool> doWebLogin(BuildContext context) async {
  final cookie = await webLoginNative();
  bool valid(String c) => c.split(';').any((part) {
        final p = part.trim();
        return p.startsWith('u=') && p.length > 2;
      });
  if (valid(cookie)) {
    HupuApi.cookie = cookie;
    Store.data['cookie'] = cookie;
    Store.save();
    unread.value = await ExtraApi.unreadCount();
    if (context.mounted) snack(context, '登录成功');
    return true;
  }
  if (!context.mounted) return false;
  // 非安卓/原生通道不可用：系统浏览器打开 + 粘贴 Cookie 兜底
  final ctrl = TextEditingController();
  final pasted = await showDialog<String>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Text('网页登录'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('安卓版将直接打开虎扑登录页；当前环境请在浏览器登录虎扑后，粘贴含 u= 的 Cookie。'),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            maxLines: 3,
            decoration: const InputDecoration(
              hintText: '粘贴虎扑 Cookie（含 u=）',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, ctrl.text.trim()),
          child: const Text('保存登录'),
        ),
      ],
    ),
  );
  if (pasted != null && valid(pasted)) {
    HupuApi.cookie = pasted;
    Store.data['cookie'] = pasted;
    Store.save();
    unread.value = await ExtraApi.unreadCount();
    if (context.mounted) snack(context, '登录成功');
    return true;
  }
  if (pasted != null && pasted.isNotEmpty && context.mounted) {
    snack(context, 'Cookie 缺少 u= 登录段');
  }
  return false;
}

// ---------- 消息中心 ----------
class MessagesPage extends StatefulWidget {
  const MessagesPage({super.key});
  @override
  State<MessagesPage> createState() => _MessagesPageState();
}

class _MessagesPageState extends State<MessagesPage> {
  static const _tabs = [(2, '回复'), (1, '@我'), (3, '点亮')];
  int _tab = 0;
  List<Map<String, String>> _items = [];
  String _next = '';
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _error = null;
      _next = '';
    });
    try {
      final (items, next) = await ExtraApi.messages(_tabs[_tab].$1);
      if (!mounted || gen != _gen) return;
      setState(() {
        _items = items;
        _next = next;
        _loading = false;
      });
      unread.value = await ExtraApi.unreadCount();
    } catch (e) {
      if (mounted && gen == _gen) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _next.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final (items, next) = await ExtraApi.messages(
        _tabs[_tab].$1,
        pageStr: _next,
      );
      if (!mounted) return;
      final seen = _items
          .map((x) => '${x['type']}/${x['tid']}/${x['pid']}/${x['time']}')
          .toSet();
      setState(() {
        _items = [
          ..._items,
          ...items.where(
            (x) =>
                seen.add('${x['type']}/${x['tid']}/${x['pid']}/${x['time']}'),
          ),
        ];
        _next = next;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(
          context,
          '消息中心',
          actions: [
            IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
          ],
        ),
        body: Column(
          children: [
            officialTabs(
              labels: _tabs.map((e) => e.$2).toList(),
              selected: _tab,
              expand: true,
              onTap: (n) {
                if (n != _tab) {
                  setState(() => _tab = n);
                  _load();
                }
              },
            ),
            Expanded(
              child: TabSwipe(
                onPrev: () {
                  if (_tab > 0) {
                    setState(() => _tab--);
                    _load();
                  }
                },
                onNext: () {
                  if (_tab < _tabs.length - 1) {
                    setState(() => _tab++);
                    _load();
                  }
                },
                child: !ExtraApi.loggedIn
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('请先登录后查看消息'),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: () async {
                                if (await doWebLogin(context) && mounted) {
                                  _load();
                                }
                              },
                              child: const Text('网页登录'),
                            ),
                          ],
                        ),
                      )
                    : _loading
                        ? skeletonList()
                        : _error != null
                            ? errorRetry(_error!, _load)
                            : RefreshIndicator(
                                onRefresh: _load,
                                color: const Color(kRed),
                                child: NotificationListener<ScrollNotification>(
                                  onNotification: (n) {
                                    if (n.metrics.pixels >
                                        n.metrics.maxScrollExtent - 600) {
                                      _loadMore();
                                    }
                                    return false;
                                  },
                                  child: ListView.builder(
                                    physics:
                                        const AlwaysScrollableScrollPhysics(
                                      parent: BouncingScrollPhysics(),
                                    ),
                                    padding: const EdgeInsets.only(bottom: 112),
                                    itemCount: _items.length + 1,
                                    itemBuilder: (_, n) {
                                      if (n == _items.length) {
                                        return Padding(
                                          padding: const EdgeInsets.all(20),
                                          child: Center(
                                            child: _loadingMore
                                                ? const CircularProgressIndicator()
                                                : Text(
                                                    _next.isEmpty
                                                        ? (_items.isEmpty
                                                            ? '暂无消息'
                                                            : '没有更多了')
                                                        : '上滑加载更多',
                                                  ),
                                          ),
                                        );
                                      }
                                      final item = _items[n];
                                      final tid = item['tid'] ?? '';
                                      return Card(
                                        child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          onTap: tid.isEmpty || tid == '0'
                                              ? null
                                              : () => Navigator.push(
                                                    context,
                                                    MaterialPageRoute(
                                                      builder: (_) => PostPage(
                                                        Post(
                                                            tid,
                                                            item['title'] ??
                                                                ''),
                                                      ),
                                                    ),
                                                  ),
                                          child: Padding(
                                            padding: const EdgeInsets.all(14),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    CircleAvatar(
                                                      radius: 16,
                                                      backgroundImage:
                                                          (item['avatar'] ?? '')
                                                                  .isEmpty
                                                              ? null
                                                              : NetImageProvider(
                                                                  item[
                                                                      'avatar']!,
                                                                ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    Expanded(
                                                      child: Text(
                                                        item['user'] ?? '',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                    ),
                                                    Text(
                                                      item['time'] ?? '',
                                                      style: const TextStyle(
                                                        fontSize: 11,
                                                        color:
                                                            Color(0xFF868D96),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 8),
                                                Text(
                                                  item['content'] ?? '',
                                                  style: const TextStyle(
                                                    fontSize: 14.5,
                                                    height: 1.5,
                                                  ),
                                                ),
                                                if ((item['quote'] ?? '')
                                                    .isNotEmpty) ...[
                                                  const SizedBox(height: 6),
                                                  Text(
                                                    '引用：${item['quote']}',
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      color: Color(0xFF868D96),
                                                    ),
                                                  ),
                                                ],
                                                if ((item['title'] ?? '')
                                                    .isNotEmpty) ...[
                                                  const SizedBox(height: 6),
                                                  Text(
                                                    '原帖：${item['title']}',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      color: Color(kRed),
                                                    ),
                                                  ),
                                                ],
                                                if ((item['lights'] ?? '')
                                                    .isNotEmpty)
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                      top: 6,
                                                    ),
                                                    child: Text(
                                                      '亮了 ${item['lights']}',
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        color: Color(kRed),
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- 浏览历史 ----------
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});
  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  @override
  Widget build(BuildContext context) {
    final entries =
        (Store.data[historyKey()] as List? ?? []).map((e) => m(e)).toList();
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(
          context,
          '浏览历史',
          actions: [
            if (entries.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: '清空',
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (_) => AlertDialog(
                      title: const Text('清空全部浏览历史？'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('清空'),
                        ),
                      ],
                    ),
                  );
                  if (ok == true) {
                    Store.data[historyKey()] = [];
                    Store.save();
                    setState(() {});
                  }
                },
              ),
          ],
        ),
        body: entries.isEmpty
            ? const Center(child: Text('暂无浏览历史'))
            : ListView.builder(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 112),
                itemCount: entries.length,
                itemBuilder: (_, n) {
                  final e = entries[n];
                  return Dismissible(
                    key: ValueKey(s(e['tid'])),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: const Color(kRed),
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 20),
                      child: const Icon(Icons.delete, color: Colors.white),
                    ),
                    onDismissed: (_) {
                      final list = List.of(
                        Store.data[historyKey()] as List? ?? [],
                      );
                      list.removeWhere((x) => s(m(x)['tid']) == s(e['tid']));
                      Store.data[historyKey()] = list;
                      Store.save();
                      setState(() {});
                    },
                    child: PostCard(
                      Post(
                        s(e['tid']),
                        s(e['title']),
                        img: s(e['img']),
                        author: s(e['author']),
                        label: s(e['label']),
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

// ---------- 频道管理 ----------
class ChannelManagePage extends StatefulWidget {
  const ChannelManagePage({super.key});
  @override
  State<ChannelManagePage> createState() => _ChannelManagePageState();
}

class _ChannelManagePageState extends State<ChannelManagePage> {
  late List<String> _order;
  late Set<String> _hidden;

  @override
  void initState() {
    super.initState();
    _order = List<String>.from(Store.data['channelOrder'] ?? []);
    _hidden = List<String>.from(Store.data['channelHidden'] ?? []).toSet();
    for (final id in _defaultChannelIds) {
      if (!_order.contains(id)) _order.add(id);
    }
    for (final c in _channels) {
      if (!_order.contains(c.$1)) {
        _order.add(c.$1);
        if (!_defaultChannelIds.contains(c.$1)) _hidden.add(c.$1);
      }
    }
  }

  void _save() {
    Store.data['channelOrder'] = _order;
    Store.data['channelHidden'] = _hidden.toList();
    Store.save();
  }

  @override
  Widget build(BuildContext context) {
    final byId = {for (final c in _channels) c.$1: c};
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(
          context,
          '频道管理',
          actions: [
            TextButton(
              onPressed: () {
                setState(() {
                  _order = [
                    ..._defaultChannelIds,
                    ..._channels
                        .map((c) => c.$1)
                        .where((id) => !_defaultChannelIds.contains(id)),
                  ];
                  _hidden = _channels
                      .map((c) => c.$1)
                      .where((id) => !_defaultChannelIds.contains(id))
                      .toSet();
                });
                _save();
              },
              child: const Text('恢复默认'),
            ),
          ],
        ),
        body: ReorderableListView.builder(
          padding: const EdgeInsets.only(bottom: 112),
          itemCount: _order.length,
          onReorder: (oldIndex, newIndex) {
            setState(() {
              if (newIndex > oldIndex) newIndex--;
              final id = _order.removeAt(oldIndex);
              _order.insert(newIndex, id);
            });
            _save();
          },
          itemBuilder: (_, n) {
            final id = _order[n];
            final channel = byId[id]!;
            final core = _coreChannelIds.contains(id);
            return Card(
              key: ValueKey(id),
              child: ListTile(
                leading: const Icon(
                  Icons.drag_handle,
                  color: Color(0xFFB8BCC4),
                ),
                title: Text(channel.$2),
                subtitle: core ? const Text('核心频道') : null,
                trailing: Switch(
                  value: !_hidden.contains(id),
                  onChanged: core
                      ? null
                      : (v) {
                          setState(() {
                            if (v) {
                              _hidden.remove(id);
                            } else {
                              _hidden.add(id);
                            }
                          });
                          _save();
                        },
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

// ---------- 联赛榜单 ----------
class StandingsPage extends StatefulWidget {
  final String initialLeague;
  const StandingsPage({super.key, this.initialLeague = 'nba'});
  @override
  State<StandingsPage> createState() => _StandingsPageState();
}

class _StandingsPageState extends State<StandingsPage> {
  int _league = 0;
  int _tab = 0; // 0 榜单 1 球员榜
  int _group = 0;
  Map<String, dynamic>? _standings;
  List<Map<String, dynamic>> _leaders = [];
  bool _loading = true;
  Object? _error;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    final idx = ExtraApi.leagues.indexWhere(
      (l) => l.$1 == widget.initialLeague,
    );
    if (idx >= 0) _league = idx;
    _load();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    final (id, label, dataId, _) = ExtraApi.leagues[_league];
    setState(() {
      _loading = true;
      _error = null;
      _group = 0;
    });
    try {
      final standings = await ExtraApi.standings(id, label, dataId);
      if (!mounted || gen != _gen) return;
      setState(() {
        _standings = standings;
        _loading = false;
      });
    } catch (e) {
      if (mounted && gen == _gen) {
        setState(() {
          _standings = null;
          _error = e;
          _loading = false;
        });
      }
    }
    try {
      final leaders = await ExtraApi.playerLeaders(id, dataId);
      if (mounted && gen == _gen) setState(() => _leaders = leaders);
    } catch (_) {
      if (mounted && gen == _gen) setState(() => _leaders = []);
    }
  }

  void _switchLeague(int n) {
    if (n < 0 || n >= ExtraApi.leagues.length || n == _league) return;
    setState(() => _league = n);
    _load();
  }

  Widget _tableTab() {
    if (_loading && _standings == null) return skeletonList();
    if (_error != null && _standings == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$_error'.replaceFirst('Exception: ', '')),
            const SizedBox(height: 10),
            FilledButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }
    final groups = l(_standings?['groups']);
    if (groups.isEmpty) return const Center(child: Text('暂无榜单数据'));
    final group = m(groups[_group.clamp(0, groups.length - 1)]);
    final columns = l(group['columns']).map(s).toList();
    final rows = l(group['rows']);
    return Column(
      children: [
        if (groups.length > 1)
          SizedBox(
            height: 46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              children: [
                for (var n = 0; n < groups.length; n++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(s(m(groups[n])['title'])),
                      selected: _group == n,
                      onSelected: (_) => setState(() => _group = n),
                    ),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  s(group['title']),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                s(_standings?['source']),
                style: const TextStyle(fontSize: 11, color: Color(0xFF868D96)),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            color: const Color(kRed),
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: const EdgeInsets.only(bottom: 112),
              itemCount: rows.length + 1,
              itemBuilder: (_, n) {
                if (n == 0) {
                  return Card(
                    color:
                        Theme.of(context).colorScheme.surfaceContainerHighest,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 34,
                            child: Text(
                              '#',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const Expanded(
                            child: Text(
                              '球队/球员',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          for (final c in columns)
                            SizedBox(
                              width: 62,
                              child: Text(
                                c,
                                textAlign: TextAlign.end,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                }
                final row = m(rows[n - 1]);
                final values = l(row['values']).map(s).toList();
                final rank = int.tryParse(s(row['rank'])) ?? 99;
                final leagueId = ExtraApi.leagues[_league].$1;
                return Card(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => TeamPage(
                          s(row['name']),
                          logo: s(row['logo']),
                          league: leagueId,
                          teamId: s(row['teamId']),
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 34,
                            child: Text(
                              s(row['rank']),
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: rank <= 3
                                    ? const Color(kRed)
                                    : const Color(0xFF868D96),
                              ),
                            ),
                          ),
                          if (s(row['logo']).isNotEmpty) ...[
                            netImg(
                              s(row['logo']),
                              w: 24,
                              h: 24,
                              fit: BoxFit.contain,
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: Text(
                              s(row['name']),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          for (var c = 0; c < columns.length; c++)
                            SizedBox(
                              width: 62,
                              child: Text(
                                c < values.length ? values[c] : '–',
                                textAlign: TextAlign.end,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: [
                                    '积分',
                                    '总分',
                                    '战力分',
                                    '胜率',
                                  ].contains(columns[c])
                                      ? FontWeight.w800
                                      : FontWeight.normal,
                                  color: [
                                    '积分',
                                    '总分',
                                    '战力分',
                                    '胜率',
                                  ].contains(columns[c])
                                      ? const Color(kRed)
                                      : null,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _playersTab() {
    if (_leaders.isEmpty) {
      return const Center(child: Text('该赛事暂无球员单项榜'));
    }
    return RefreshIndicator(
      onRefresh: _load,
      color: const Color(kRed),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.only(bottom: 112),
        itemCount: _leaders.length,
        itemBuilder: (_, n) =>
            _LeaderCard(_leaders[n], league: ExtraApi.leagues[_league].$1),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(
          context,
          '联赛榜单',
          actions: [
            IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
          ],
        ),
        body: Column(
          children: [
            officialTabs(
              labels: ExtraApi.leagues.map((l) => l.$2).toList(),
              selected: _league,
              onDoubleTapSelected: _load,
              onTap: _switchLeague,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Row(
                children: [
                  Text(
                    '${ExtraApi.leagues[_league].$2} · ${ExtraApi.leagues[_league].$4}',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('榜单')),
                      ButtonSegment(value: 1, label: Text('球员榜')),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (v) => setState(() => _tab = v.first),
                  ),
                ],
              ),
            ),
            Expanded(
              child: TabSwipe(
                onPrev: () => _switchLeague(_league - 1),
                onNext: () => _switchLeague(_league + 1),
                child: _tab == 0 ? _tableTab() : _playersTab(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LeaderCard extends StatefulWidget {
  final Map<String, dynamic> category;
  final String league;
  const _LeaderCard(this.category, {required this.league});
  @override
  State<_LeaderCard> createState() => _LeaderCardState();
}

class _LeaderCardState extends State<_LeaderCard> {
  List<Map<String, dynamic>> _full = [];
  bool _loadingFull = false;

  @override
  Widget build(BuildContext context) {
    final players = _full.isNotEmpty
        ? _full
        : l(widget.category['players']).map((e) => m(e)).toList();
    final query = s(widget.category['query']);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    s(widget.category['name']),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (query.isNotEmpty && _full.isEmpty)
                  TextButton(
                    onPressed: _loadingFull
                        ? null
                        : () async {
                            setState(() => _loadingFull = true);
                            try {
                              final full = await ExtraApi.leaderTop10(query);
                              if (mounted) {
                                setState(() {
                                  _full = full;
                                  _loadingFull = false;
                                });
                              }
                            } catch (_) {
                              if (mounted) setState(() => _loadingFull = false);
                            }
                          },
                    child: Text(_loadingFull ? '加载中…' : '前 10'),
                  ),
              ],
            ),
            if (players.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  '点「前 10」加载',
                  style: TextStyle(color: Color(0xFF868D96)),
                ),
              ),
            for (final player in players)
              InkWell(
                onTap: s(player['playerId']).isEmpty
                    ? null
                    : () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PlayerPage(
                              s(player['playerId']),
                              name: s(player['name']),
                              league: widget.league.toUpperCase(),
                              logo: s(player['photo']),
                            ),
                          ),
                        ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 30,
                        child: Text(
                          '${player['rank']}',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: i(player['rank']) <= 3
                                ? const Color(kRed)
                                : const Color(0xFF868D96),
                          ),
                        ),
                      ),
                      CircleAvatar(
                        radius: 15,
                        backgroundImage: s(player['photo']).isEmpty
                            ? null
                            : NetImageProvider(s(player['photo'])),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s(player['name']),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              [
                                s(player['team']),
                                s(player['detail']),
                              ].where((x) => x.isNotEmpty).join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF868D96),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        s(player['value']),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: Color(kRed),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------- 发帖（文字/图片上传） ----------
class NewPostPage extends StatefulWidget {
  final int topicId;
  final String zoneName;
  const NewPostPage({super.key, this.topicId = 0, this.zoneName = ''});
  @override
  State<NewPostPage> createState() => _NewPostPageState();
}

class _NewPostPageState extends State<NewPostPage> {
  final _titleCtrl = TextEditingController();
  final _contentCtrl = TextEditingController();
  final _pathCtrl = TextEditingController();
  Zone? _zone;
  List<Zone> _zones = [];
  final List<List<int>> _images = [];
  bool _publishing = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    if (widget.topicId > 0) {
      _zone = Zone(widget.topicId, widget.zoneName, '', '');
    }
    _loadZones();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    _pathCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadZones() async {
    try {
      final cats = await HupuApi.zones();
      if (!mounted) return;
      setState(() {
        _zones = cats.expand((c) => c.$2).toList();
        // 我的关注优先
        final followed = (Store.data['followedZones'] as List? ?? [])
            .map(
              (e) => Zone(
                i(m(e)['id']),
                s(m(e)['name']),
                s(m(e)['logo']),
                s(m(e)['count']),
              ),
            )
            .toList();
        final seen = followed.map((z) => z.topicId).toSet();
        _zones = [...followed, ..._zones.where((z) => seen.add(z.topicId))];
      });
    } catch (_) {}
  }

  Future<void> _pickImages() async {
    final picked = await pickImagesNative();
    if (picked.isNotEmpty) {
      setState(() => _images.addAll(picked.take(9 - _images.length)));
      return;
    }
    if (!mounted) return;
    // 非安卓兜底：输入本地图片路径
    final path = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('添加图片'),
        content: TextField(
          controller: _pathCtrl,
          decoration: const InputDecoration(
            hintText: '本地图片路径',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _pathCtrl.text.trim()),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    if (path != null && path.isNotEmpty) {
      try {
        final bytes = await File(path).readAsBytes();
        if (mounted) setState(() => _images.add(bytes));
      } catch (_) {
        if (mounted) snack(context, '读取图片失败');
      }
    }
  }

  Future<void> _publish() async {
    if (_publishing) return;
    if (!ExtraApi.loggedIn) {
      final ok = await doWebLogin(context);
      if (!ok) return;
    }
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      snack(context, '请填写标题');
      return;
    }
    if (_zone == null) {
      snack(context, '请选择专区');
      return;
    }
    setState(() {
      _publishing = true;
      _status = _images.isEmpty ? '发布中…' : '上传图片中…';
    });
    try {
      final urls = <String>[];
      for (var n = 0; n < _images.length; n++) {
        if (mounted) {
          setState(() => _status = '上传图片 ${n + 1}/${_images.length}…');
        }
        urls.add(await ExtraApi.uploadImage(_images[n]));
      }
      if (mounted) setState(() => _status = '发布中…');
      final signature = s(Store.data['signature']);
      final content = _contentCtrl.text.trim();
      final full = signature.isEmpty
          ? content
          : (content.isEmpty ? signature : '$content\n$signature');
      final tid = await ExtraApi.createThread(
        _zone!.topicId,
        title,
        full,
        urls,
      );
      if (!mounted) return;
      snack(context, '发帖成功');
      Navigator.pop(context, tid);
    } catch (e) {
      if (mounted) {
        setState(() {
          _publishing = false;
          _status = '';
        });
        snack(context, '发帖失败：$e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SwipeBack(
      child: Scaffold(
        appBar: topBar(
          context,
          '发帖',
          actions: [
            TextButton(
              onPressed: _publishing ? null : _publish,
              child: Text(
                _publishing ? _status : '发布',
                style: const TextStyle(
                  color: Color(kRed),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        body: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(Icons.forum_outlined, color: Color(kRed)),
                title: Text(_zone == null ? '选择专区' : _zone!.name),
                subtitle: const Text('帖子将发布到该专区'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final picked = await showModalBottomSheet<Zone>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => SafeArea(
                      child: SizedBox(
                        height: MediaQuery.of(context).size.height * 0.7,
                        child: Column(
                          children: [
                            const Padding(
                              padding: EdgeInsets.all(16),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  '选择专区',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: _zones.isEmpty
                                  ? const Center(child: Text('专区加载中…'))
                                  : ListView.builder(
                                      itemCount: _zones.length,
                                      itemBuilder: (_, n) {
                                        final z = _zones[n];
                                        return ListTile(
                                          leading: ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                            child: netImg(z.logo, w: 36, h: 36),
                                          ),
                                          title: Text(z.name),
                                          subtitle: z.count.isEmpty
                                              ? null
                                              : Text(z.count),
                                          onTap: () =>
                                              Navigator.pop(context, z),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                  if (picked != null && mounted) {
                    setState(() => _zone = picked);
                  }
                },
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _titleCtrl,
              maxLength: 80,
              decoration: const InputDecoration(
                hintText: '标题',
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(8)),
                  borderSide: BorderSide.none,
                ),
              ),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _contentCtrl,
              minLines: 8,
              maxLines: 20,
              decoration: const InputDecoration(
                hintText: '说点什么…',
                filled: true,
                alignLabelWithHint: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(8)),
                  borderSide: BorderSide.none,
                ),
              ),
              style: const TextStyle(fontSize: 15, height: 1.6),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.emoji_emotions_outlined),
                  tooltip: '虎扑表情',
                  onPressed: () => showEmojiPicker(context, _contentCtrl),
                ),
                IconButton(
                  icon: const Icon(Icons.image_outlined),
                  tooltip: '添加图片',
                  onPressed: _images.length >= 9 ? null : _pickImages,
                ),
                Text(
                  '${_images.length}/9 张图片',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF868D96),
                  ),
                ),
                const Spacer(),
                if (_status.isNotEmpty)
                  Text(
                    _status,
                    style: const TextStyle(fontSize: 12, color: Color(kRed)),
                  ),
              ],
            ),
            if (_images.isNotEmpty) ...[
              const SizedBox(height: 10),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                ),
                itemCount: _images.length,
                itemBuilder: (_, n) => Stack(
                  children: [
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(
                          Uint8List.fromList(_images[n]),
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: InkWell(
                        onTap: () => setState(() => _images.removeAt(n)),
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: const BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close,
                            size: 14,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _publishing ? null : _publish,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(kRed),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: Text(_publishing ? _status : '发布帖子'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- 投篮热图（官方 14 分区半场，750×616 坐标系） ----------
class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendDot(this.color, this.label);
  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(fontSize: 11)),
        ],
      );
}

class HotMap extends StatelessWidget {
  final List<Map<String, String>> zones;
  const HotMap(this.zones, {super.key});
  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: AspectRatio(
        aspectRatio: 750 / 616,
        child: CustomPaint(painter: _HotMapPainter(zones)),
      ),
    );
  }
}

class _HotMapPainter extends CustomPainter {
  final List<Map<String, String>> zones;
  _HotMapPainter(this.zones);

  Map<String, String>? _zone(int index) {
    for (final z in zones) {
      if (i(z['area']) == index + 1) return z;
    }
    return index < zones.length ? zones[index] : null;
  }

  Color _fill(Map<String, String>? z) {
    if (z == null) return const Color(0xFFE6E8EB);
    // 优先用接口下发的官方颜色（color 字段），此前被忽略、只按
    // level 猜色，与官方不一致；无 color 时才按 level 回退。
    final hex = (z['color'] ?? '').replaceAll('#', '').trim();
    if (hex.length == 6 || hex.length == 8) {
      final v = int.tryParse(hex, radix: 16);
      if (v != null) return Color(hex.length == 6 ? 0xFF000000 | v : v);
    }
    return switch (z['level']) {
      '1' => const Color(0xFFFF781F),
      '3' => const Color(0xFF45B5F5),
      _ => const Color(0xFFFFD600),
    };
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final sx = size.width / 750;
    final sy = size.height / 616;
    Offset pt(double x, double y) => Offset(x * sx, y * sy);
    Path poly(List<(double, double)> points) {
      final path = Path()..moveTo(points.first.$1 * sx, points.first.$2 * sy);
      for (final p in points.skip(1)) {
        path.lineTo(p.$1 * sx, p.$2 * sy);
      }
      return path..close();
    }

    // 扇形分区（以篮筐 375,80 为圆心，左右严格对称、无缝拼接）：
    // 此前手绘贝塞尔路径左右不对称、区域间有白缝与重叠，显示错误。
    // 0 篮下圆 r125；1/2/3 近框环 r125-235；4-8 中距离环 r235-340；
    // 10/11/12 三分外扇区；9/13 底角三分矩形。
    Path sector(double r1, double r2, double a1, double a2) {
      Rect rect(double r) =>
          Rect.fromLTWH((375 - r) * sx, (80 - r) * sy, 2 * r * sx, 2 * r * sy);
      final path = Path()
        ..arcTo(rect(r2), a1 * math.pi / 180, (a2 - a1) * math.pi / 180, true)
        ..arcTo(rect(r1), a2 * math.pi / 180, (a1 - a2) * math.pi / 180, false)
        ..close();
      return path;
    }

    final paths = <(int, Path)>[
      (10, sector(340, 900, 110, 190)),
      (11, sector(340, 900, 70, 110)),
      (12, sector(340, 900, -10, 70)),
      (8, sector(235, 340, 144, 200)),
      (7, sector(235, 340, 108, 144)),
      (6, sector(235, 340, 72, 108)),
      (5, sector(235, 340, 36, 72)),
      (4, sector(235, 340, -20, 36)),
      (1, sector(125, 235, 120, 215)),
      (2, sector(125, 235, 60, 120)),
      (3, sector(125, 235, -35, 60)),
      (9, poly([(0, 0), (65, 0), (65, 113), (0, 113)])),
      (13, poly([(750, 0), (750, 113), (685, 113), (685, 0)])),
      (
        0,
        Path()
          ..addOval(
            Rect.fromLTWH(
                (375 - 125) * sx, (80 - 125) * sy, 250 * sx, 250 * sy),
          ),
      ),
    ];
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = Colors.white.withValues(alpha: .92);
    for (final (idx, path) in paths) {
      canvas.drawPath(path, Paint()..color = _fill(_zone(idx)));
      canvas.drawPath(path, stroke);
    }
    // 球场白线
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = Colors.white.withValues(alpha: .88);
    canvas.drawRect(Rect.fromLTWH(255 * sx, 0, 240 * sx, 285 * sy), line);
    canvas.drawOval(
      Rect.fromLTWH((375 - 90) * sx, (285 - 90) * sy, 180 * sx, 180 * sy),
      line,
    );
    canvas.drawLine(
      pt(330, 52),
      pt(420, 52),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = Colors.white,
    );
    canvas.drawOval(
      Rect.fromLTWH((375 - 14) * sx, (70 - 14) * sy, 28 * sx, 28 * sy),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white,
    );
    // 区域标注
    const labels = <(int, double, double, double)>[
      (0, 375, 150, 11.5),
      (1, 219, 170, 11),
      (2, 375, 262, 11),
      (3, 531, 170, 11),
      (4, 648, 169, 10.5),
      (5, 544, 312, 11),
      (6, 375, 367, 11),
      (7, 206, 312, 11),
      (8, 102, 169, 10.5),
      (9, 33, 56, 8.5),
      (10, 128, 495, 11.5),
      (11, 375, 540, 11.5),
      (12, 622, 495, 11.5),
      (13, 717, 56, 8.5),
    ];
    final scale = (size.width / 345).clamp(0.78, 1.12);
    for (final (idx, lx, ly, fontSize) in labels) {
      final z = _zone(idx);
      if (z == null) continue;
      void drawText(String text, double y, double sizePx, FontWeight weight) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: TextStyle(
              fontSize: sizePx * scale,
              fontWeight: weight,
              color: const Color(0xFF1A1C24),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        painter.paint(
          canvas,
          Offset(lx * sx - painter.width / 2, y * sy - painter.height / 2),
        );
      }

      drawText(z['fgp'] ?? '', ly - 9, fontSize, FontWeight.w800);
      drawText(
        '${z['fgm']}/${z['fgs']}',
        ly + 14,
        fontSize - 1.5,
        FontWeight.w500,
      );
    }
  }

  @override
  bool shouldRepaint(_HotMapPainter old) => old.zones != zones;
}
