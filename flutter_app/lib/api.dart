import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const kRed = 0xFFEA0E20;
const _mobileUA =
    'Mozilla/5.0 (Linux; Android 12; Pixel 6) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/112.0.0.0 Mobile Safari/537.36';
const _appUA =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 kanqiu/8.2.99';

String s(dynamic v) => v == null ? '' : v.toString();
int i(dynamic v) => v is num ? v.toInt() : int.tryParse(s(v)) ?? 0;
Map<String, dynamic> m(dynamic v) =>
    v is Map ? v.map((k, e) => MapEntry(k.toString(), e)) : {};
List<dynamic> l(dynamic v) => v is List ? v : const [];
String normUrl(String u) {
  if (u.startsWith('//')) return 'https:$u';
  if (u.startsWith('http://')) return 'https://${u.substring(7)}';
  return u;
}

/// 球员照片高清版。实测根源：photo 带 resize,m_lfit,h_88/crop,w_65
/// 小裁切，big_photo 原图是 1920x1080 横版；旧 hdUrl 只替换 resize,w_
/// 既去不掉 crop 小图，横版塞进 92x114 竖框 cover 后有效像素更少。
/// 统一剥掉原 OSS 参数重新申请。
String hdUrl(String u) {
  var url = normUrl(u);
  if (url.isEmpty) return url;
  if (url.contains('hoopchina.com.cn') || url.contains('aliyuncs.com')) {
    final base = url.split('?').first;
    return '$base?x-oss-process=image/resize,m_lfit,w_800,h_800';
  }
  return url;
}

/// 球员详情竖版大图：按 92x114 显示框 6 倍申请居中竖裁，
/// 保证 3x 屏 cover 后仍有富余像素。
String portraitUrl(String u) {
  var url = normUrl(u);
  if (url.isEmpty) return url;
  if (url.contains('hoopchina.com.cn') || url.contains('aliyuncs.com')) {
    final base = url.split('?').first;
    return '$base?x-oss-process=image/resize,m_lfit,h_684/crop,w_552,g_center';
  }
  return url;
}

String stripHtml(String h) => h
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n\n')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .trim();

class Post {
  final String tid, title, img, author, time, label;
  final int replies, lights, recommend;
  final int hotRank, hotHeat;
  final bool pinned;
  const Post(
    this.tid,
    this.title, {
    this.img = '',
    this.author = '',
    this.time = '',
    this.label = '',
    this.replies = 0,
    this.lights = 0,
    this.recommend = 0,
    this.hotRank = 0,
    this.hotHeat = 0,
    this.pinned = false,
  });
}

class MatchItem {
  final String id, statusDesc, competition, date;
  final List<Map<String, String>> sides;
  final String scoreBizType, scoreBizNo, topName, topNum;
  final String businessType, subBusinessType, liveRoomLink, scoreCountText;
  final int startTimeStamp;
  const MatchItem(
    this.id,
    this.statusDesc,
    this.competition,
    this.date,
    this.sides,
    this.scoreBizType,
    this.scoreBizNo,
    this.topName,
    this.topNum, {
    this.businessType = '',
    this.subBusinessType = '',
    this.liveRoomLink = '',
    this.scoreCountText = '',
    this.startTimeStamp = 0,
  });
  DateTime? get startTime => startTimeStamp > 0
      ? DateTime.fromMillisecondsSinceEpoch(startTimeStamp)
      : DateTime.tryParse(date);
  bool get isBasketball =>
      businessType == 'basketball' ||
      subBusinessType == 'basketball' ||
      liveRoomLink.contains('bball/live') ||
      competition.toUpperCase().contains('NBA') ||
      competition.toUpperCase().contains('CBA') ||
      competition.toUpperCase().contains('WNBA');
  bool get isEsports =>
      businessType == 'esports' ||
      subBusinessType == 'lol' ||
      subBusinessType == 'kog' ||
      scoreBizType.startsWith('lol_') ||
      scoreBizType.startsWith('kog_');
  bool get isFootball =>
      businessType == 'football' ||
      subBusinessType == 'football' ||
      liveRoomLink.contains('soccer');
  String get league {
    final c = competition.toUpperCase();
    if (c.contains('CBA')) return 'CBA';
    if (c.contains('WNBA')) return 'WNBA';
    if (c.contains('CUBA')) return 'CUBA';
    return 'NBA';
  }

  bool get live =>
      statusDesc.contains('进行') ||
      statusDesc.contains('节') ||
      statusDesc.contains('半场');
}

class Zone {
  final int topicId;
  final String name, logo, count;
  const Zone(this.topicId, this.name, this.logo, this.count);
}

/// Windows 全页面加载失败深查（v1.0.27）：
/// 旧逻辑只有一条路：读到系统代理就只走代理（"PROXY x; DIRECT" 的
/// 回退 Dart 并不保证执行，代理死了全站死），没读到就只走环境变量
/// 直连（开了 Clash 系统代理/PAC 时直连被墙也全站死）。现在做
/// 多通道自动回退：系统代理 → 直连 → 环境变量，任一成功就记住
/// 该通道后续全走它（含图片/POST）；403/407/502/503/504 也换通道
/// 重试（代理出口 IP 被 WAF 拦时直连可能通）。
/// 证书：杀毒软件 SSL 扫描/代理 MITM 会让握手失败，仅对虎扑及
/// 相关域名放行坏证书。UA：HttpClient 默认 Dart UA 易被 WAF 拦，
/// 统一设移动 UA（各接口再按需覆盖）。
const kAppVersion = '1.0.62';

String? _winProxy;
bool _winProxyLoaded = false;
String? windowsSystemProxy() {
  if (!Platform.isWindows) return null;
  if (_winProxyLoaded) return _winProxy;
  _winProxyLoaded = true;
  try {
    const key =
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
    String regVal(String name) {
      final r = Process.runSync('reg', ['query', key, '/v', name]);
      for (final line in r.stdout.toString().split('\n')) {
        final idx = line.indexOf('REG_SZ');
        if (idx >= 0) return line.substring(idx + 6).trim();
      }
      return '';
    }

    final en = Process.runSync('reg', ['query', key, '/v', 'ProxyEnable']);
    if (en.stdout.toString().contains('0x1')) {
      var v = regVal('ProxyServer');
      if (v.contains('=')) {
        final parts = {
          for (final seg in v.split(';'))
            if (seg.contains('='))
              seg.split('=').first.trim().toLowerCase():
                  seg.split('=').last.trim()
        };
        v = parts['https'] ?? parts['http'] ?? '';
      }
      v = v.replaceFirst(RegExp(r'^https?://'), '').split('/').first.trim();
      if (v.contains(':')) _winProxy = 'PROXY $v';
    }
    if (_winProxy == null) {
      // PAC 模式（AutoConfigURL）：Clash 等常把 PAC 挂在代理端口上，
      // 取其 host:port 当代理试一次，失败会自动回退直连。
      final pac = regVal('AutoConfigURL');
      final m = RegExp(r'https?://([^/]+)').firstMatch(pac);
      final hp = m?.group(1) ?? '';
      if (hp.contains(':')) _winProxy = 'PROXY $hp';
    }
  } catch (_) {}
  return _winProxy;
}

final _clients = <String, HttpClient>{};
String? _workingMode;

String _effectiveMode(String mode) =>
    mode == 'auto' ? (windowsSystemProxy() != null ? 'proxy' : 'env') : mode;

HttpClient _configureClient(HttpClient c, String effective) {
  c.connectionTimeout = const Duration(seconds: 12);
  c.userAgent = _mobileUA;
  c.badCertificateCallback = (cert, host, port) =>
      host.endsWith('hupu.com') ||
      host.endsWith('hoopchina.com.cn') ||
      host.contains('dongqiudi') ||
      host.endsWith('aliyuncs.com');
  // 'auto' 客户端（图片共享客户端）每次请求动态取已验证通道：
  // 框架 NetworkImage 只造一个共享 HttpClient，若在 API 验证出可用
  // 通道前就按死代理/环境变量定死，图片全灭而接口正常（v1.0.29
  // Windows 实证：资讯文字全出、hoopchina 图片全失败）。
  c.findProxy = (uri) {
    final eff = effective == 'auto'
        ? _effectiveMode(_workingMode ?? 'auto')
        : effective;
    return switch (eff) {
      'direct' => 'DIRECT',
      'proxy' => windowsSystemProxy() ?? 'DIRECT',
      _ => HttpClient.findProxyFromEnvironment(uri),
    };
  };
  return c;
}

HttpClient newHttpClient([String mode = 'auto']) {
  final effective = _effectiveMode(mode);
  return _clients.putIfAbsent(
    effective,
    // 必须绕开 HttpOverrides 造真实客户端：HttpOverrides.global 已设为
    // AppHttpOverrides，直接 HttpClient() 会回调 createHttpClient，
    // 而它又走 newHttpClient，缓存还没写入就无限递归 → Stack Overflow
    // （v1.0.27 Windows 实证）。runZoned 内无 createHttpClient 覆盖，
    // HttpClient() 落到默认真实实现，不再回调。
    () => _configureClient(
      HttpOverrides.runZoned(() => HttpClient()),
      effective,
    ),
  );
}

/// 图片/上传等默认客户端走已验证可用的通道
HttpClient transportClient() => newHttpClient(_workingMode ?? 'auto');

class AppHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      // super.createHttpClient 是默认真实实现，不回调本类，无递归；
      // 每次给新客户端（调用方可能 close，不能发共享缓存客户端），
      // 配置与已验证通道一致。
      _configureClient(super.createHttpClient(context), 'auto');
}

/// 统一请求层：GET 多通道回退，成功通道粘性复用；失败抛带各通道
/// 原因的异常，错误页直接显示，便于定位代理/证书/防火墙问题。
Future<({int status, String body})> httpFetch(
  String method,
  String url, {
  Map<String, String> headers = const {},
  Object? jsonBody,
  List<int>? bytes,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final isGet = method.toUpperCase() == 'GET';
  final modes = <String>[];
  void addMode(String m) {
    if (!modes.contains(m)) modes.add(m);
  }

  if (_workingMode != null) addMode(_workingMode!);
  if (isGet) {
    if (windowsSystemProxy() != null) addMode('proxy');
    addMode('direct');
    addMode('env');
  } else if (modes.isEmpty) {
    addMode('auto');
  }
  final errors = <String>[];
  for (final mode in modes) {
    try {
      final req = await newHttpClient(mode).openUrl(method, Uri.parse(url));
      headers.forEach(req.headers.set);
      if (jsonBody != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(jsonBody));
      } else if (bytes != null) {
        req.add(bytes);
      }
      final resp = await req.close().timeout(timeout);
      final body = await resp
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(timeout);
      if (isGet &&
          const {403, 407, 502, 503, 504}.contains(resp.statusCode) &&
          mode != modes.last) {
        errors.add('$mode: HTTP ${resp.statusCode}');
        continue;
      }
      _workingMode = _effectiveMode(mode);
      return (status: resp.statusCode, body: body);
    } catch (e) {
      errors.add('$mode: $e');
      if (!isGet) break;
    }
  }
  throw Exception(
    '网络请求失败（${errors.join(' | ')}）'
    '${Platform.isWindows ? '。若浏览器能上网，请在 Windows 防火墙/杀毒软件中放行 hupuhub.exe，并检查系统代理是否开启' : ''}',
  );
}

/// 图片字节走与接口相同的多通道回退（系统代理→直连→环境变量）。
/// 框架 Image.network 的共享客户端单通道定死，代理规则对图片域名
/// （i*.hoopchina.com.cn）与接口域名（*.hupu.com）不一致时图片全灭。
Future<Uint8List> httpFetchBytes(String url) async {
  var u = normUrl(url);
  // Windows 端 WebP 解码不可靠，OSS 参数改回 jpg（安卓保持原样）
  if (Platform.isWindows) u = u.replaceAll('format,webp', 'format,jpg');
  final modes = <String>[];
  void addMode(String mm) {
    if (!modes.contains(mm)) modes.add(mm);
  }

  if (_workingMode != null) addMode(_workingMode!);
  if (windowsSystemProxy() != null) addMode('proxy');
  addMode('direct');
  addMode('env');
  final errors = <String>[];
  for (final mode in modes) {
    try {
      final req = await newHttpClient(mode).getUrl(Uri.parse(u));
      req.headers.set('User-Agent', _mobileUA);
      req.headers.set('Referer', 'https://m.hupu.com/');
      req.headers.set('Accept', 'image/avif,image/webp,image/*,*/*;q=0.8');
      final resp = await req.close().timeout(const Duration(seconds: 20));
      final chunks = await resp.toList().timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200) {
        errors.add('$mode: HTTP ${resp.statusCode}');
        continue;
      }
      _workingMode = _effectiveMode(mode);
      final bb = BytesBuilder(copy: false);
      for (final c in chunks) {
        bb.add(c);
      }
      return bb.takeBytes();
    } catch (e) {
      errors.add('$mode: $e');
    }
  }
  throw Exception('图片请求失败（${errors.join(' | ')}）');
}

class HupuApi {
  static String cookie = '';

  static Future<String> get(
    String url, {
    bool app = false,
    bool desktop = false,
  }) async {
    final r = await httpFetch('GET', url, headers: {
      'User-Agent': desktop
          ? 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36'
          : app
              ? _appUA
              : _mobileUA,
      'Accept': 'application/json, text/html, */*',
      'Accept-Language': 'zh-CN,zh;q=0.9',
      'Referer': 'https://bbs.hupu.com/',
      if (cookie.isNotEmpty) 'Cookie': cookie,
    });
    if (r.status >= 400) {
      throw Exception(
          '接口返回 HTTP ${r.status}：${r.body.length > 120 ? r.body.substring(0, 120) : r.body}');
    }
    return r.body;
  }

  static Map<String, dynamic> nextData(String html) {
    final match = RegExp(
      r'<script id="__NEXT_DATA__" type="application/json">(.*?)</script>',
      dotAll: true,
    ).firstMatch(html);
    if (match == null) return {};
    final root = m(jsonDecode(match.group(1)!));
    return m(m(root['props'])['pageProps']);
  }

  /// 频道资讯（无广告：过滤广告/推广角标与活动卡）
  static Future<List<Post>> news(String tagCode, {int preCount = 0}) async {
    final body = await get(
      'https://games.mobileapi.hupu.com/1/8.2.99/basketballapi/news/v2/newsList?tagCode=$tagCode&preCount=$preCount&pageSize=20',
      app: true,
    );
    final arr = l(m(m(jsonDecode(body))['result'])['data']);
    final out = <Post>[];
    final seen = <String>{};
    for (final e in arr) {
      final o = m(e);
      final linkType = s(o['linkType']).toUpperCase();
      final link = s(o['link']);
      if (linkType == 'AD' || linkType == 'GAME' || linkType == 'CUSTOM') {
        continue;
      }
      if (link.contains('activity-static') || link.contains('minigame')) {
        continue;
      }
      var ad = false;
      var pinned = false;
      for (final b in l(o['badge'])) {
        final n = s(m(b)['name']);
        if (n == '广告' || n == '推广') ad = true;
        if (n == '置顶') pinned = true;
      }
      if (ad) continue;
      var tid = s(o['tid']);
      if (tid.isEmpty) {
        tid = RegExp(r'(\d{5,})').firstMatch(link)?.group(1) ?? '';
      }
      final title = s(o['title']).trim();
      if (tid.isEmpty || title.isEmpty || !seen.add(tid)) continue;
      out.add(
        Post(
          tid,
          title,
          img: normUrl(s(o['img'])),
          replies: i(o['replies']),
          lights: i(o['lights']),
          pinned: pinned,
          time: s(o['publishTime']).length > 16
              ? s(o['publishTime']).substring(0, 16)
              : s(o['publishTime']),
        ),
      );
    }
    return out;
  }

  static Future<List<Post>> homeFeed() async {
    final pp = nextData(await get('https://m.hupu.com'));
    return l(pp['res'])
        .map((e) {
          final o = m(e);
          final imgs = l(o['source']).map((x) => normUrl(s(x))).toList();
          return Post(
            s(o['tid']),
            s(o['title']),
            img: imgs.isEmpty ? '' : imgs.first,
            label: s(o['label']),
            replies: i(o['replies']),
            lights: i(o['lights']),
          );
        })
        .where((p) => p.tid.isNotEmpty && p.title.isNotEmpty)
        .toList();
  }

  /// 热榜是话题聚合榜（实测 res 每条只有 tagId/tagName/heat/rank/icon，
  /// 无 tid/title），旧解析按帖子字段取 title 全为空被过滤，整页空白。
  /// 现按话题解析：标题=话题名，tid 用 'hot:<tagId>' 标记，
  /// 点击由 PostCard 转搜索该话题。SSR 恒返回前 30 条、无分页参数。
  static Future<List<Post>> hot() async {
    final pp = nextData(await get('https://m.hupu.com/hot'));
    final res = l(pp['res']);
    // 热榜统一纯文字卡片（用户拍板）：接口 icon 多为蓝色通用占位图，
    // 少数唯一图也与无图卡混排不整齐，故全部去掉配图；卡片以大排名
    // 数字 + 热度数值 + 热度条填充右侧，不留空白。
    return res
        .map((e) {
          final o = m(e);
          return Post(
            'hot:${s(o['tagId'])}',
            s(o['tagName']),
            hotRank: i(o['rank']),
            hotHeat: i(o['heat']),
          );
        })
        .where((p) => p.title.isNotEmpty)
        .toList();
  }

  static Future<(List<Post>, String)> walkingStreet({int page = 1}) async {
    // 实测：?page=N 每页 10 条新帖；?cursor= 被忽略恒返回第一页。
    final url =
        'https://m.hupu.com/api/v2/bbs/walkingStreet/threads?page=$page';
    final body = await get(url);
    final data = m(m(jsonDecode(body))['data']);
    final threads = l(data['threadList'] ?? data['threads'] ?? data['list']);
    var next = s(data['stamp']);
    if (next == '0') next = '';
    if (next.isEmpty && threads.isNotEmpty) {
      final last = m(threads.last);
      next = s(last['lastPostTime'] ?? last['createTime']);
    }
    final posts =
        threads.map((e) => parseThread(m(e))).whereType<Post>().toList();
    return (posts, next);
  }

  static Post? parseThread(Map<String, dynamic> o) {
    final tid = s(o['tid'] ?? o['id']);
    final title = stripHtml(s(o['title'])).trim();
    if (tid.isEmpty || title.isEmpty) return null;
    var img = '';
    final pics = l(o['picList'] ?? o['pics'] ?? o['images']);
    if (pics.isNotEmpty) {
      img = normUrl(
        pics.first is Map ? s(m(pics.first)['url']) : s(pics.first),
      );
    }
    if (img.isEmpty) {
      img = normUrl(s(o['img'] ?? o['picture'] ?? o['cover']));
      if (img.isEmpty && o['pic'] is String) img = normUrl(s(o['pic']));
    }
    return Post(
      tid,
      title,
      img: img,
      author: s(o['username'] ?? o['userName'] ?? m(o['author'])['puname']),
      time: () {
        final raw = s(o['time'] ?? o['createdAtFormat']);
        if (raw.isNotEmpty) return raw;
        final ts = i(o['addtime'] ?? o['addTime']);
        if (ts <= 0) return '';
        final d = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
        String two(int v) => v.toString().padLeft(2, '0');
        return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
      }(),
      label: s(o['forum_name'] ?? o['topicName']),
      replies: i(o['replies'] ?? o['replyNum']),
      lights: i(o['lights'] ?? o['lightNum']),
      recommend: i(o['recommendNum'] ?? o['recNum']),
      pinned: o['isTop'] == true ||
          s(o['top']) == '1' ||
          s(o['is_top']) == '1' ||
          s(o['isTop']) == '1',
    );
  }

  /// 全量赛程（电竞含全部官方场次，只滤讨论室/休赛期）
  static Future<List<(String, List<MatchItem>)>> schedule(String tag) async {
    final body = await get(
      'https://match-api.hupu.com/1/8.2.10/matchallapi/bff/standard/getScheduleListByTagForH5?businessType=common&datasource=navigation&businessId=$tag',
    );
    final result = m(m(jsonDecode(body))['result']);
    final out = <(String, List<MatchItem>)>[];
    for (final d in l(result['dayGameData'])) {
      final day = m(d);
      final dayTime = s(day['dayTime']);
      final matches = <MatchItem>[];
      for (final e in l(day['matchData'])) {
        final o = m(e);
        final comp = s(o['matchIntroduction'] ?? o['matchName']);
        if (comp.startsWith('讨论室') || comp.startsWith('休赛期')) continue;
        if (tag == 'cba' && !comp.toUpperCase().startsWith('CBA')) continue;
        final sides = l(m(o['againstInfo'])['memberInfos']).map((x) {
          final mm = m(x);
          return {
            'name': s(mm['memberName']),
            'logo': normUrl(s(mm['memberLogo'])),
            'score': s(mm['memberBaseScore']),
            'memberId': s(mm['memberId']),
            'seriesScore': s(mm['memberBigScore']),
          };
        }).toList();
        final si = m(o['scoreItemInfo']);
        final key = m(o['scoreItemKey']);
        matches.add(
          MatchItem(
            s(o['matchId']),
            s(o['matchStatusDesc']),
            comp,
            s(o['matchStartDate']).isEmpty ? dayTime : s(o['matchStartDate']),
            sides,
            s(si['scoreOutBizType']).isEmpty
                ? s(key['outBizType'])
                : s(si['scoreOutBizType']),
            s(si['scoreOutBizNo']).isEmpty
                ? s(key['outBizNo'])
                : s(si['scoreOutBizNo']),
            s(si['name']),
            s(si['scoreNum']),
            businessType: s(o['businessType']),
            subBusinessType: s(o['subMatchBusinessType']),
            liveRoomLink: s(o['liveRoomLink']),
            scoreCountText: s(o['scoreCountText']),
            startTimeStamp: i(o['matchStartTimeStamp']),
          ),
        );
      }
      if (matches.isNotEmpty) {
        out.add((
          s(day['dateBlock']).isEmpty ? dayTime : s(day['dateBlock']),
          matches,
        ));
      }
    }
    return out;
  }

  static Future<List<(String, List<Zone>)>> zones() async {
    final pp = nextData(await get('https://m.hupu.com/zone'));
    final out = <(String, List<Zone>)>[];
    for (final e in l(pp['data'])) {
      final o = m(e);
      final topics = l(o['topicList'])
          .map((t) {
            final to = m(t);
            return Zone(
              i(to['topicId']),
              s(to['topicName']),
              normUrl(s(to['topicLogo'])),
              s(to['count']),
            );
          })
          .where((z) => z.topicId > 0)
          .toList();
      if (topics.isNotEmpty) out.add((s(o['name']), topics));
    }
    return out;
  }

  static Future<(Map<String, String>, List<Post>, String)> zonePosts(
    int topicId, {
    String cursor = '',
    String sort = 'reply',
  }) async {
    // 最新发布 / 24小时榜走桌面版（官方分类）：-postdate / -hot
    if (sort == 'post' || sort == 'hot') {
      final page = cursor.isEmpty ? 1 : i(cursor);
      final suffix = sort == 'post' ? '-postdate' : '-hot';
      final html = await get(
        'https://bbs.hupu.com/$topicId$suffix${page > 1 ? '-$page' : ''}',
        desktop: true,
      );
      final match = RegExp(
        r'window\.\$\$data=(\{.*?\})</script>',
        dotAll: true,
      ).firstMatch(html);
      if (match == null) return (<String, String>{}, <Post>[], '');
      final root = m(jsonDecode(match.group(1)!));
      final threads = m(m(root['topic'])['threads']);
      final posts = l(threads['list'])
          .map((e) => parseThread(m(e)))
          .whereType<Post>()
          .toList();
      final total = i(threads['total']);
      return (
        <String, String>{},
        posts,
        (page < total && posts.isNotEmpty) ? '${page + 1}' : '',
      );
    }
    if (cursor.isNotEmpty) {
      final parts = cursor.split('|');
      final page = parts.first;
      final raw = parts.length > 1 ? parts.sublist(1).join('|') : '';
      final body = await get(
        'https://m.hupu.com/api/v2/bbs/topicThreads?topicId=$topicId&page=$page&cursor=${Uri.encodeQueryComponent(raw)}',
      );
      final data = m(m(jsonDecode(body))['data']);
      final threads = l(data['topicThreads']);
      final next = s(data['nextCursor']);
      return (
        <String, String>{},
        threads.map((e) => parseThread(m(e))).whereType<Post>().toList(),
        next.isEmpty ? '' : '${i(page) + 1}|$next',
      );
    }
    final pp = nextData(await get('https://m.hupu.com/zone/$topicId'));
    final zd = m(pp['zoneData']);
    final info = {
      'name': s(zd['name']),
      'logo': normUrl(s(zd['logo'])),
      'desc': s(zd['desc']),
      'followed': s(zd['followedUserNum']),
      'threads': s(zd['allThreadNum']),
    };
    final pl = m(pp['postList']);
    final threads = l(pl['topicThreads']);
    final next = s(pl['nextCursor']);
    return (
      info,
      threads.map((e) => parseThread(m(e))).whereType<Post>().toList(),
      next.isEmpty ? '' : '2|$next',
    );
  }

  static Future<List<Post>> search(String q, {int page = 1}) async {
    final body = await get(
      'https://m.hupu.com/api/v2/search2?keyword=${Uri.encodeQueryComponent(q)}&puid=0&type=posts&topicId=0&page=$page',
    );
    final root = m(jsonDecode(body));
    final data = m(root['data']);
    // 实测结构：data.result.data（旧代码找 data.list 永远为空，搜索失效根源）
    final result = m(data['result']);
    final list = l(
      result['data'] ?? data['list'] ?? data['threads'] ?? root['result'],
    );
    final out = <Post>[];
    for (final e in list) {
      final o = m(e);
      final p = parseThread(m(o['data'] ?? o));
      if (p != null) out.add(p);
    }
    return out;
  }

  static Future<List<String>> hotSearches() async {
    final pp = nextData(await get('https://m.hupu.com/search'));
    return l(m(pp['hotInfo'])['list'])
        .map((e) => s(m(e)['name']).trim())
        .where((x) => x.isNotEmpty)
        .toList();
  }

  static Future<Map<String, dynamic>> postDetail(String tid) async {
    final pp = nextData(await get('https://m.hupu.com/bbs/$tid.html'));
    // 接口结构已变更：旧 threadData.data.modules 不再存在，
    // 正文/标题在 threadInfo.t_detail，作者在 threadInfo.t_author
    //（实测 2026-12-25，旧解析导致正文与图片全空）。
    final ti = m(pp['threadInfo']);
    final detail = m(ti['t_detail']);
    final author = m(ti['t_author']);
    final basic = m(m(m(pp['threadData'])['data'])['basicInfo']);
    final basicAuthor = m(basic['author']);
    var title = s(detail['title']);
    if (title.isEmpty) title = s(m(ti['t_desc'])['title']);
    var content = s(detail['content']);
    if (content.isEmpty) content = s(m(ti['t_desc'])['desc']);
    final repliesData = m(pp['initialRepliesData']);
    List<Map<String, String>> parseComments(dynamic arr) => l(arr)
        .map((e) {
          final o = m(e);
          final u = m(o['user']);
          final quote = m(o['quote'] ?? o['quote_info']);
          final cImgs = <String>[
            ...RegExp(r'<img[^>]+(?:src|data-src)="([^"]+)"')
                .allMatches(s(o['content']))
                .map((x) => normUrl(x.group(1)!)),
            ...l(o['images']).map((x) => normUrl(s(m(x)['url'] ?? x))),
          ].where((x) => x.startsWith('http')).toSet().join('|');
          return {
            'pid': s(o['pid']),
            'user': s(u['username']),
            'uid': s(u['puid'] ?? u['uid']),
            'avatar': normUrl(s(u['header'])),
            'content': stripHtml(s(o['content'])),
            'images': cImgs,
            'lights': s(o['allLightCount'] ?? o['lights'] ?? o['light']),
            'replies': s(o['replies'] ?? o['replyNum']),
            'time': s(o['createDt'] ?? u['createDt']),
            'quoteUser': s(quote['username'] ?? m(quote['user'])['username']),
            'quoteContent': stripHtml(s(quote['content'])),
            'quotePid': s(quote['pid']),
            'isAuthor': (o['lz'] == true || i(o['is_lz']) == 1) ? '1' : '',
          };
        })
        .where(
          (c) => c['content']!.isNotEmpty || (c['images'] ?? '').isNotEmpty,
        )
        .toList();
    final imgs = RegExp(
      r'<img[^>]+(?:src|data-src|data-original)="([^"]+)"',
    )
        .allMatches(content)
        .map((x) => normUrl(x.group(1)!))
        .where((u) => u.startsWith('http'))
        .toSet()
        .toList();
    final links = RegExp(r'href="(https?://[^"]+)"')
        .allMatches(content)
        .map((x) => x.group(1)!)
        .where((u) => !u.contains('hupu.com') && !u.endsWith('.jpg'))
        .toSet()
        .take(5)
        .toList();
    return {
      'title': title,
      'content': stripHtml(content),
      'author': s(author['username']).isEmpty
          ? s(basicAuthor['name'])
          : s(author['username']),
      'authorUid': s(author['puid'] ?? basicAuthor['puid']),
      'avatar': normUrl(s(author['header'])),
      'time': s(detail['update']),
      'images': imgs,
      'links': links,
      'light': parseComments(repliesData['lightReplies']),
      'replies': parseComments(repliesData['initialReplies']),
    };
  }

  // ---------- 评分 / 比赛详情 / 球员（对齐 Mac 版 score_tree + basketballapi） ----------
  static const _bball =
      'https://games.mobileapi.hupu.com/1/8.2.10/basketballapi';
  static const _football = 'https://football-api.hupu.com/3/8.0.73';
  static const _scoreApi =
      'https://games.mobileapi.hupu.com/1/8.0.99/bplcommentapi/bpl/score_tree';
  static const _commentApi =
      'https://games.mobileapi.hupu.com/1/8.0.99/bplcommentapi/bpl/comment';

  static Future<String> _scoreGet(String url) async {
    final r = await httpFetch('GET', url, headers: {
      'User-Agent':
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
      'Accept': 'application/json, text/plain, */*',
      'Referer': 'https://m.hupu.com/score/detail.html',
      if (cookie.isNotEmpty) 'Cookie': cookie,
    });
    return r.body;
  }

  static String _firstOf(Map<String, dynamic> info, String key) {
    final v = info[key];
    if (v is List && v.isNotEmpty) {
      final x = s(v.first);
      if (x.isNotEmpty && x != 'null') return x;
    }
    return '';
  }

  static String _buildStats(Map<String, dynamic> info) {
    final bb = <String>[];
    void add(String k, String suf) {
      final v = _firstOf(info, k);
      if (v.isNotEmpty) bb.add('$v$suf');
    }

    add('pts', '分');
    add('reb', '板');
    add('ast', '助');
    if (_firstOf(info, 'stl') != '0') add('stl', '断');
    if (_firstOf(info, 'blk') != '0') add('blk', '帽');
    if (bb.isNotEmpty || _firstOf(info, 'minutes').isNotEmpty) {
      final tail = <String>[];
      final pm = _firstOf(info, 'plusMinus');
      if (pm.isNotEmpty) {
        tail.add(
          '正负 ${pm.startsWith('-') || pm.startsWith('+') || pm == '0' ? pm : '+$pm'}',
        );
      }
      final mins = _firstOf(info, 'minutes');
      if (mins.isNotEmpty) tail.add(mins);
      return [bb.join(' '), ...tail].where((x) => x.isNotEmpty).join(' · ');
    }
    final fb = <String>[];
    if (_firstOf(info, 'goal') != '0' && _firstOf(info, 'goal').isNotEmpty) {
      fb.add('⚽${_firstOf(info, 'goal')}');
    }
    if (_firstOf(info, 'assist') != '0' &&
        _firstOf(info, 'assist').isNotEmpty) {
      fb.add('👟${_firstOf(info, 'assist')}');
    }
    if (fb.isNotEmpty) return fb.join(' ');
    final k = _firstOf(info, 'killCount');
    final d = _firstOf(info, 'deathCount');
    final a = _firstOf(info, 'assistCount');
    if (k.isNotEmpty && d.isNotEmpty && a.isNotEmpty) {
      final bo = _firstOf(info, 'lol_bo');
      return bo.isEmpty ? 'KDA $k/$d/$a' : 'KDA $k/$d/$a · $bo';
    }
    return _firstOf(info, 'desc');
  }

  static Future<(String, String)> _resolveMatchNode(
    String bizType,
    String bizNo,
  ) async {
    var type = bizType;
    var no = bizNo;
    for (var n = 0; n < 3; n++) {
      if (type.endsWith('_match') || type.endsWith('_first')) return (type, no);
      try {
        final body = await _scoreGet(
          '$_scoreApi/getSelfByBizKey?outBizType=$type&outBizNo=$no',
        );
        final links = l(m(m(jsonDecode(body))['data'])['linkNodes']);
        Map<String, dynamic>? parent;
        for (final e in links) {
          final o = m(e);
          if (s(o['target']) == 'PARENT') parent = m(o['outBizKey']);
        }
        if (parent == null) return (type, no);
        final t = s(parent['outBizType']);
        final nn = s(parent['outBizNo']);
        if (t.isEmpty || nn.isEmpty) return (type, no);
        type = t;
        no = nn;
      } catch (_) {
        return (type, no);
      }
    }
    return (type, no);
  }

  // 评分榜内存缓存：电竞逐局数据量大，重复进页/直播刷新不重复请求
  static final _boardCache = <String, (DateTime, Map<String, dynamic>)>{};
  static final _boardInflight = <String, Future<Map<String, dynamic>>>{};

  /// 整场评分榜：上溯比赛级节点，电竞多局聚合
  static Future<Map<String, dynamic>> scoreBoard(
    String bizType,
    String bizNo,
  ) {
    if (bizType.isEmpty || bizNo.isEmpty) {
      return Future.value(
          {'title': '', 'raterText': '', 'items': [], 'groups': []});
    }
    final key = '$bizType/$bizNo';
    final hit = _boardCache[key];
    if (hit != null &&
        DateTime.now().difference(hit.$1) < const Duration(seconds: 60)) {
      return Future.value(hit.$2);
    }
    return _boardInflight.putIfAbsent(key, () async {
      try {
        final (mt, mn) = await _resolveMatchNode(bizType, bizNo);
        final board = await _scoreBoardByNode(mt, mn);
        _boardCache[key] = (DateTime.now(), board);
        return board;
      } finally {
        _boardInflight.remove(key);
      }
    });
  }

  static Future<Map<String, dynamic>> _scoreBoardByNode(
    String mt,
    String mn, {
    bool withGroups = true,
  }) async {
    final body = await _scoreGet(
      '$_scoreApi/getCurAndSubNodeByBizKey?outBizType=$mt&outBizNo=$mn&relation=CHILD&page=1&pageSize=100',
    );
    final data = m(m(jsonDecode(body))['data']);
    final self = m(m(data['self'])['node']);
    final raters = i(self['summedScorePersonCount']);
    final list = l(m(data['pageResult'])['data']);
    // 电竞：子节点全是单局 bo，逐局聚合
    final boNodes = <(String, String, String)>[];
    for (final e in list) {
      final node = m(m(e)['node']);
      final bt = s(node['bizType']);
      final bn = s(node['bizId']);
      if ((bt.endsWith('_bo') || bt.endsWith('_first')) && bn.isNotEmpty) {
        boNodes.add((bt, bn, s(node['name'])));
      }
    }
    if (boNodes.isNotEmpty && boNodes.length == list.length) {
      // 逐局并行请求（原串行逐局+逐局查分组约 11 个请求排队，是进页慢根源）；
      // 分组与逐局同时请求，子局不再各自查分组
      final groupsFuture = _scoreGroups(mt, mn);
      final subs = await Future.wait([
        for (final (bt, bn, _) in boNodes)
          _scoreBoardByNode(bt, bn, withGroups: false)
              .catchError((_) => <String, dynamic>{}),
      ]);
      final merged = <Map<String, String>>[];
      for (var n = 0; n < boNodes.length; n++) {
        final boName = boNodes[n].$3;
        for (final it in l(subs[n]['items'])) {
          final item = Map<String, String>.from(
            m(it).map((k, v) => MapEntry(k, s(v))),
          );
          if (boName.isNotEmpty) {
            item['stats'] = [
              boName,
              item['stats'] ?? '',
            ].where((x) => x.isNotEmpty).join(' · ');
          }
          merged.add(item);
        }
      }
      if (merged.isNotEmpty) {
        merged.sort((a, b) => i(b['scoreCount']).compareTo(i(a['scoreCount'])));
        // 电竞官方评分页：保留逐局结构（局次切换/全场对比/趣评）
        final bos = <Map<String, dynamic>>[];
        for (final (bt, bn, boName) in boNodes) {
          final boItems = merged
              .where((it) => (it['stats'] ?? '').startsWith(boName))
              .toList();
          if (boItems.isNotEmpty) {
            bos.add({'name': boName, 'items': boItems});
          }
        }
        var groups = await groupsFuture;
        if (groups.isEmpty && boNodes.isNotEmpty) {
          groups = await _scoreGroups(boNodes.first.$1, boNodes.first.$2);
        }
        return {
          'title': s(self['name']),
          'raterText': raters > 0 ? '$raters人参与评分' : '',
          'items': merged,
          'groups': groups,
          'bos': bos,
        };
      }
    }
    final items = <Map<String, String>>[];
    for (final e in list) {
      final node = m(m(e)['node']);
      final info = m(node['infoJson']);
      final score = double.tryParse(s(node['scoreAvg'])) ?? 0;
      final count = i(node['scorePersonCount']);
      if (score <= 0 && count == 0) continue;
      var label = '';
      var labelTextDay = '', labelTextNight = '';
      var labelBgDay = '', labelBgNight = '';
      final labels = l(info['playerLabel']);
      if (labels.isNotEmpty) {
        final lo = m(labels.first);
        label = s(lo['text']);
        labelTextDay = s(lo['textColorDay']);
        labelTextNight = s(lo['textColorNight']);
        labelBgDay = s(lo['bgColorDay']);
        labelBgNight = s(lo['bgColorNight']);
      }
      // 官方评分页热门评论引用条：节点自带 hottestComments
      final hot = l(node['hottestComments']);
      final desc = _firstOf(info, 'desc').trim();
      final cover = _firstOf(info, 'cover_87x122');
      items.add({
        'bizType': s(node['bizType']),
        'bizNo': s(node['bizId']),
        'name': s(node['name']),
        'logo': normUrl(
          cover.isNotEmpty
              ? cover
              : (l(node['image']).isEmpty ? '' : s(l(node['image']).first)),
        ),
        'teamLogo': normUrl(_firstOf(info, 'teamLogo')),
        'score': score == 0 ? '' : score.toStringAsFixed(1),
        'scoreCount': '$count',
        'commentCount': s(node['commentCount']),
        // 官方数据行用 desc 全量（分/板/助/断/帽/失误/犯规），无 desc 时拼装
        'stats': (desc.contains('分') || desc.contains('K/D/A')) ? desc : _buildStats(info),
        'label': label,
        'labelTextDay': labelTextDay,
        'labelTextNight': labelTextNight,
        'labelBgDay': labelBgDay,
        'labelBgNight': labelBgNight,
        'scoreColorDay': s(node['scoreColorDay']),
        'scoreColorNight': s(node['scoreColorNight']),
        'hotComment': hot.isEmpty
            ? ''
            : s(hot.first).replaceAll(RegExp(r'\s+'), ' ').trim(),
        'itemId': _firstOf(info, 'itemId'),
        'teamId': _firstOf(info, 'teamId'),
        'desc': desc,
        'type': _firstOf(info, 'type'),
        'bo': _firstOf(info, 'lol_bo'),
      });
    }
    items.sort((a, b) => i(b['scoreCount']).compareTo(i(a['scoreCount'])));
    return {
      'title': s(self['name']),
      'raterText': raters > 0 ? '$raters人参与评分' : '',
      'items': items,
      'groups': withGroups ? await _scoreGroups(mt, mn) : [],
    };
  }

  static Future<List<Map<String, String>>> _scoreGroups(
    String mt,
    String mn,
  ) async {
    try {
      final body = await _scoreGet(
        '$_scoreApi/getSubGroups?outBizType=$mt&outBizNo=$mn',
      );
      final out = <Map<String, String>>[];
      for (final e in l(m(jsonDecode(body))['data'])) {
        final o = m(e);
        final name = s(o['groupName']);
        if (name.isEmpty) continue;
        var logo = '';
        var teamId = '';
        for (final a in l(o['groupAttributes'])) {
          final ao = m(a);
          if (s(ao['attributeKey']) == 'logo') {
            logo = s(ao['attributeValue']);
          }
          if (s(ao['attributeKey']) == 'teamId') {
            teamId = s(ao['attributeValue']);
          }
        }
        out.add({'name': name, 'logo': normUrl(logo), 'teamId': teamId});
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  static Future<Map<String, String>> scoreItemDetail(
    String bizType,
    String bizNo,
  ) async {
    final body = await _scoreGet(
      '$_scoreApi/getSelfByBizKey?outBizType=$bizType&outBizNo=$bizNo',
    );
    final node = m(m(m(jsonDecode(body))['data'])['detail']);
    final info = m(node['infoJson']);
    var label = '';
    final labels = l(info['playerLabel']);
    if (labels.isNotEmpty) label = s(m(labels.first)['text']);
    return {
      'name': s(node['name']),
      'logo': normUrl(
        l(node['image']).isEmpty ? '' : s(l(node['image']).first),
      ),
      'teamLogo': normUrl(_firstOf(info, 'teamLogo')),
      'stats': _buildStats(info),
      'label': label,
      'score': s(node['scoreAvg']),
      'scoreCount': s(node['scorePersonCount']),
      'commentCount': s(node['commentCount']),
      'myScore': s(node['userScore']),
      'itemId': _firstOf(info, 'itemId'),
      'teamId': _firstOf(info, 'teamId'),
    };
  }

  static Map<String, String> _parseScoreComment(Map<String, dynamic> c) {
    final imgs = <String>[];
    for (final e in l(c['commentContentImages'])) {
      final o = m(e);
      if (s(o['commentContentType']) == 'IMAGE') {
        final u = s(o['commentContent']);
        if (u.isNotEmpty && u != 'null') imgs.add(normUrl(u));
      }
    }
    return {
      'commentId': s(c['commentId']),
      'user':
          s(c['commentUserName']).isEmpty ? '虎扑JR' : s(c['commentUserName']),
      'avatar': normUrl(s(c['commentUserHeadImg'])),
      'content': s(c['commentContent']),
      // 图片 URL 的 x-oss-process 参数含逗号，必须用 | 拼接（同帖子评论），
      // 用逗号 join/split 会把一条 URL 拆成两条坏地址（一张能看一张失败）。
      'images': imgs.join('|'),
      'score': s(c['score']),
      'lights': s(c['lightCount']),
      'date': s(c['commentDate']),
      'subjectId': s(m(c['commentKey'])['subjectId']).isEmpty
          ? s(c['subjectId'])
          : s(m(c['commentKey'])['subjectId']),
      'hasLight': c['hasLight'] == true ? '1' : '',
      'uid': s(c['commentUserId']),
    };
  }

  static Future<List<Map<String, String>>> scoreComments(
    String bizType,
    String bizNo, {
    bool hottest = true,
  }) async {
    final out = <Map<String, String>>[];
    final seen = <String>{};
    if (hottest) {
      try {
        final body = await _scoreGet(
          '$_commentApi/list/primarySingleRow/hottest?outBizType=$bizType&outBizNo=$bizNo&clientCode=&cid=',
        );
        for (final e in l(m(jsonDecode(body))['data'])) {
          final c = _parseScoreComment(m(e));
          if (c['content']!.isNotEmpty && seen.add(c['commentId']!)) {
            out.add(c);
          }
        }
        out.sort((a, b) => i(b['lights']).compareTo(i(a['lights'])));
      } catch (_) {}
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final body = await _scoreGet(
      '$_commentApi/list/primarySingleRow?outBizType=$bizType&outBizNo=$bizNo&order=desc&queryType=latest&publishTime=$now&page=1&pageSize=50&clientCode=&cid=',
    );
    for (final e in l(m(m(jsonDecode(body))['data'])['comments'])) {
      final c = _parseScoreComment(m(e));
      if (c['content']!.isNotEmpty && seen.add(c['commentId']!)) out.add(c);
    }
    return out;
  }

  static Future<String?> _writeScore(
    String path,
    Map<String, dynamic> body, {
    String version = '8.0.99',
  }) async {
    if (cookie.isEmpty) return '请先登录';
    var v = version;
    for (var attempt = 0; attempt < 7; attempt++) {
      final r = await httpFetch(
        'POST',
        'https://games.mobileapi.hupu.com/1/$v/bplcommentapi$path',
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
          'Referer': 'https://m.hupu.com/score/detail.html',
          'Origin': 'https://m.hupu.com',
          'Cookie': cookie,
        },
        jsonBody: body,
      );
      final text = r.body;
      Map<String, dynamic> root;
      try {
        root = m(jsonDecode(text));
      } catch (_) {
        return '返回内容无法解析';
      }
      final code = i(root['code']);
      if (code == 1 || code == 200) return null;
      final msg = s(root['msg']).isEmpty ? s(root['message']) : s(root['msg']);
      if (s(root['type']) == 'LOGIN' || code == 401) return '请先登录';
      if (msg.contains('版本过旧') || msg.contains('升级到最新版本')) {
        final parts = v.split('.');
        v = '${parts[0]}.${i(parts[1]) + 1}.${parts[2]}';
        continue;
      }
      return msg.isEmpty ? '操作失败（code=$code）' : msg;
    }
    return '操作失败';
  }

  static Future<String?> saveScore(String bizType, String bizNo, int score) =>
      _writeScore(
          '/bpl/score/save',
          {
            'outBizKey': {'outBizType': bizType, 'outBizNo': bizNo},
            'score': score,
            'source': '',
          },
          version: '8.2.99');

  static Future<String?> deleteScore(String bizType, String bizNo) =>
      _writeScore('/bpl/user/record/comment/delete', {
        'outBizType': bizType,
        'outBizNo': bizNo,
        'type': 'score',
      });

  static Future<String?> publishScoreComment(
    String bizType,
    String bizNo,
    String content,
  ) =>
      _writeScore('/bpl/comment/m/publish', {
        'content': content,
        'outBizKey': {'outBizType': bizType, 'outBizNo': bizNo},
        'subjectId': '',
        'source': 'm',
      });

  static Future<String?> lightScoreComment(
    String subjectId,
    String commentId,
    bool on,
  ) =>
      _writeScore(on ? '/bpl/comment/light' : '/bpl/comment/cancelLight', {
        'commentKey': {'subjectId': subjectId, 'commentId': commentId},
      });

  static Future<Map<String, dynamic>> _result(String url) async {
    final body = await get(url, app: true);
    return m(m(jsonDecode(body))['result']);
  }

  /// 比赛详情：篮球战报/BoxScore/单节/球队统计，足球阵容/统计，通用评分
  static Future<Map<String, dynamic>> matchDetail(MatchItem match) async {
    final out = <String, dynamic>{
      'competition': match.competition,
      'statusDesc': match.statusDesc,
      'raterText': match.scoreCountText,
      'meta': '',
      'reportTitle': '',
      'report': '',
      'quarter': <String, dynamic>{},
      'teamStats': [],
      'homeBox': [],
      'awayBox': [],
      'homeName': match.sides.isNotEmpty ? match.sides[0]['name'] : '',
      'awayName': match.sides.length > 1 ? match.sides[1]['name'] : '',
      'homeLogo': match.sides.isNotEmpty ? match.sides[0]['logo'] : '',
      'awayLogo': match.sides.length > 1 ? match.sides[1]['logo'] : '',
      'homeScore': match.sides.isNotEmpty ? match.sides[0]['score'] : '',
      'awayScore': match.sides.length > 1 ? match.sides[1]['score'] : '',
      'lineups': [],
      'events': [],
      'matchTime': '',
      'awayRank': '',
      'homeRank': '',
      'board': {'title': '', 'raterText': '', 'items': [], 'groups': []},
    };
    Future<Map<String, dynamic>> board() async {
      if (match.scoreBizType.isEmpty || match.scoreBizNo.isEmpty) {
        return out['board'] as Map<String, dynamic>;
      }
      try {
        return await scoreBoard(match.scoreBizType, match.scoreBizNo);
      } catch (_) {
        return out['board'] as Map<String, dynamic>;
      }
    }

    if (match.isBasketball) {
      final results = await Future.wait([
        _result('$_bball/matchInfo?matchId=${match.id}')
            .catchError((_) => <String, dynamic>{}),
        _result('$_bball/playerMatchStats?matchId=${match.id}')
            .catchError((_) => <String, dynamic>{}),
        _result('$_bball/teamMatchStats?matchId=${match.id}')
            .catchError((_) => <String, dynamic>{}),
        _result('$_bball/teamMatchScoreTrendStats?matchId=${match.id}')
            .catchError((_) => <String, dynamic>{}),
        _result('$_bball/matchBattleReport?matchId=${match.id}')
            .catchError((_) => <String, dynamic>{}),
        board(),
      ]);
      final info = results[0] as Map<String, dynamic>;
      final players = results[1] as Map<String, dynamic>;
      final teamStats = results[2] as Map<String, dynamic>;
      final trend = results[3] as Map<String, dynamic>;
      final report = results[4] as Map<String, dynamic>;
      out['board'] = results[5];
      out['homeName'] = s(info['homeTeamName']).isEmpty
          ? out['homeName']
          : s(info['homeTeamName']);
      out['awayName'] = s(info['awayTeamName']).isEmpty
          ? out['awayName']
          : s(info['awayTeamName']);
      out['homeLogo'] = normUrl(
        s(info['homeTeamLogo']).isEmpty
            ? s(out['homeLogo'])
            : s(info['homeTeamLogo']),
      );
      out['awayLogo'] = normUrl(
        s(info['awayTeamLogo']).isEmpty
            ? s(out['awayLogo'])
            : s(info['awayTeamLogo']),
      );
      if (info['homeScore'] != null) out['homeScore'] = s(info['homeScore']);
      if (info['awayScore'] != null) out['awayScore'] = s(info['awayScore']);
      out['competition'] = s(info['competitionTypeCn']).isEmpty
          ? match.competition
          : '${s(info['competitionTypeCn'])}${s(info['competitionStageDesc'])}';
      out['matchTime'] = s(info['matchTime']);
      String rankText(dynamic rank, dynamic area) {
        final r = s(rank);
        if (r.isEmpty || r == '0' || r == 'null') return '';
        final a = s(area).toUpperCase();
        if (a == 'E' || a.contains('东')) return '东部第$r';
        if (a == 'W' || a.contains('西')) return '西部第$r';
        return '第$r';
      }

      out['awayRank'] = rankText(info['awayRank'], info['awayArea']);
      out['homeRank'] = rankText(info['homeRank'], info['homeArea']);
      out['statusDesc'] = s(m(info['frontEndMatchStatus'])['desc']).isEmpty
          ? (s(info['matchStatusChinese']).isEmpty
              ? match.statusDesc
              : s(info['matchStatusChinese']))
          : s(m(info['frontEndMatchStatus'])['desc']);
      final meta = <String>[
        if (s(info['matchTime']).isNotEmpty) s(info['matchTime']),
        if (s(info['arenaCity']).isNotEmpty) s(info['arenaCity']),
        if (i(info['attendance']) > 0) '观众 ${i(info['attendance'])}人',
        if (s(info['costTime']).isNotEmpty) '用时 ${s(info['costTime'])}',
      ];
      out['meta'] = meta.join(' · ');
      if (i(info['scoreNumber']) > 0) {
        out['raterText'] = '${i(info['scoreNumber'])}人参与评分';
      }
      List<Map<String, String>> box(dynamic arr) => l(arr)
          .map((e) {
            final o = m(e);
            return {
              'playerId': s(o['playerId']),
              'name': s(o['name']),
              'alias': s(o['alias']),
              'logo': normUrl(
                s(o['logoUrl']).isEmpty ? s(o['photo']) : s(o['logoUrl']),
              ),
              'number': s(o['number']),
              'position': s(o['position']),
              'starter': i(o['starter']) == 1 ? '首发' : '',
              'dnp': i(o['dnp']) == 1 ? '1' : '',
              'mins': s(o['mins']),
              'pts': s(o['pts']),
              'reb': s(o['reb']),
              'ast': s(o['asts']),
              'stl': s(o['stl']),
              'blk': s(o['blk']),
              'to': s(o['to']),
              'pf': s(o['pf']),
              'fg': s(o['twoPoints']),
              'fgp': s(o['fgp']),
              'tp': s(o['threePoints']),
              'tpp': s(o['tpp']),
              'ft': s(o['ft']),
              'ftp': s(o['ftp']),
              'pm': s(o['plusMinus']),
              'score': s(o['userScoreAvg']),
              'scoreCount': s(o['userScoreCount']),
            };
          })
          .where(
            (x) =>
                x['name']!.isNotEmpty &&
                !x['playerId']!.contains('-team-') &&
                x['name'] != '命中率' &&
                !x['name']!.endsWith('总计'),
          )
          .toList();
      out['homeBox'] = box(players['homePlayers']);
      out['awayBox'] = box(players['awayPlayers']);
      out['teamStats'] = l(teamStats['data'])
          .map((e) {
            final o = m(e);
            return {
              'name': s(o['name']),
              'home': s(o['home']),
              'away': s(o['away']),
              'homeVal': s(o['homeVal']),
              'awayVal': s(o['awayVal']),
            };
          })
          .where((x) => x['name']!.isNotEmpty)
          .toList();
      // 单节比分由走势推算
      final intervals = l(m(trend['x'])['intervals']);
      final events = l(trend['pointsEventList']);
      if (intervals.isNotEmpty && events.isNotEmpty) {
        final labels = <String>[];
        final home = <String>[];
        final away = <String>[];
        var prevH = 0;
        var prevA = 0;
        for (final q in intervals) {
          final qo = m(q);
          Map<String, dynamic>? endEv;
          for (final e in events) {
            if (i(m(e)['time']) <= i(qo['end'])) endEv = m(e);
          }
          if (endEv == null) continue;
          labels.add(
            s(qo['quarter']).replaceFirst('第', '').replaceFirst('节', ''),
          );
          home.add('${(i(endEv['homeScore']) - prevH).clamp(0, 999)}');
          away.add('${(i(endEv['awayScore']) - prevA).clamp(0, 999)}');
          prevH = i(endEv['homeScore']);
          prevA = i(endEv['awayScore']);
        }
        if (labels.isNotEmpty) {
          labels.add('总分');
          home.add(
            s(out['homeScore']).isEmpty ? '$prevH' : s(out['homeScore']),
          );
          away.add(
            s(out['awayScore']).isEmpty ? '$prevA' : s(out['awayScore']),
          );
          out['quarter'] = {'labels': labels, 'home': home, 'away': away};
        }
      }
      out['events'] = events
          .map((e) {
            final o = m(e);
            return {
              'quarter': s(o['quarter']),
              'score': '${s(o['awayScore'])}-${s(o['homeScore'])}',
              'event': s(o['event']),
            };
          })
          .where((x) => x['event']!.isNotEmpty)
          .toList();
      out['reportTitle'] = s(report['title']);
      out['report'] = stripHtml(s(report['recap']));
    } else if (match.isFootball) {
      final results = await Future.wait([
        _result('$_football/match/info?matchId=${match.id}')
            .catchError((_) => <String, dynamic>{}),
        _result('$_football/match/teamMatchStats?matchId=${match.id}')
            .catchError((_) => <String, dynamic>{}),
        _result('$_football/match/matchLineup?matchId=${match.id}')
            .catchError((_) => <String, dynamic>{}),
        board(),
      ]);
      final info = results[0] as Map<String, dynamic>;
      final stats = results[1] as Map<String, dynamic>;
      final lineup = results[2] as Map<String, dynamic>;
      out['board'] = results[3];
      if (s(info['homeTeamName']).isNotEmpty) {
        out['homeName'] = s(info['homeTeamName']);
      }
      if (s(info['awayTeamName']).isNotEmpty) {
        out['awayName'] = s(info['awayTeamName']);
      }
      if (s(info['homeLogo']).isNotEmpty) {
        out['homeLogo'] = normUrl(s(info['homeLogo']));
      }
      if (s(info['awayLogo']).isNotEmpty) {
        out['awayLogo'] = normUrl(s(info['awayLogo']));
      }
      if (info['homeScore'] != null) out['homeScore'] = s(info['homeScore']);
      if (info['awayScore'] != null) out['awayScore'] = s(info['awayScore']);
      out['teamStats'] = l(stats['itemList'])
          .map((e) {
            final o = m(e);
            return {
              'name': s(o['name']),
              'home': s(o['homeVal']),
              'away': s(o['awayVal']),
              'homeVal': s(o['homeVal']).replaceAll('%', ''),
              'awayVal': s(o['awayVal']).replaceAll('%', ''),
            };
          })
          .where((x) => x['name']!.isNotEmpty)
          .toList();
      List<Map<String, String>> lineupPlayers(
        Map<String, dynamic> dto,
        String key,
        String tag,
      ) {
        return l(dto[key])
            .map((e) {
              final item = m(e);
              final p = m(item['playerDTO']);
              final evs = <String>[];
              for (final ev in l(item['eventList'])) {
                final eo = m(ev);
                final min = "${s(eo['timeMin'])}'";
                switch (s(eo['eventCode'])) {
                  case 'GOAL':
                  case 'PENALTY_GOAL':
                    evs.add('⚽ $min');
                  case 'OWN_GOAL':
                    evs.add('⚽(乌龙) $min');
                  case 'ASSIST':
                    evs.add('👟 $min');
                  case 'YELLOW_CARD':
                    evs.add('🟨 $min');
                  case 'RED_CARD':
                  case 'YELLOW_RED_CARD':
                    evs.add('🟥 $min');
                  case 'SUBSTITUTION_IN':
                    evs.add('⬆️ $min');
                  case 'SUBSTITUTION_OUT':
                    evs.add('⬇️ $min');
                }
              }
              return {
                'playerId':
                    s(p['playerId']).isEmpty ? s(p['newId']) : s(p['playerId']),
                'name': s(p['name']),
                'logo': normUrl(s(p['avatar'])),
                'number': s(item['shirtNumber']).isEmpty
                    ? s(p['shirtNumber'])
                    : s(item['shirtNumber']),
                'position': s(item['position']).isEmpty
                    ? s(p['position'])
                    : s(item['position']),
                'starter': tag,
                'score': s(item['rating']),
                'stats': evs.join(' '),
              };
            })
            .where((x) => x['name']!.isNotEmpty)
            .toList();
      }

      final lineups = <Map<String, dynamic>>[];
      for (final (key, nameKey) in [
        ('homeTeamMatchLineupDTO', 'homeName'),
        ('awayTeamMatchLineupDTO', 'awayName'),
      ]) {
        final dto = m(lineup[key]);
        if (dto.isEmpty) continue;
        lineups.add({
          'team': s(out[nameKey]),
          'formation': s(dto['formation']),
          'players': [
            ...lineupPlayers(dto, 'starterList', '首发'),
            ...lineupPlayers(dto, 'substituteList', '替补'),
          ],
        });
      }
      out['lineups'] = lineups;
      // 足球战报
      for (final rel in ['BATTLE_REPORT', 'HALF_BATTLE_REPORT']) {
        try {
          final r = await _result(
            '$_bball/news/battleReport?relationId=${match.id}&relationType=$rel',
          );
          if (s(r['beginContent']).isNotEmpty) {
            out['report'] = stripHtml(s(r['beginContent']));
            break;
          }
        } catch (_) {}
      }
    } else {
      out['board'] = await board();
    }
    final b = out['board'] as Map<String, dynamic>;
    if (s(b['raterText']).isNotEmpty) out['raterText'] = s(b['raterText']);
    return out;
  }

  static Map<String, dynamic> _parseTable(Map<String, dynamic> t) {
    final headers = l(t['tableHeaderFieldList'])
        .map((e) => s(m(e)['fieldCnName']))
        .where((x) => x.isNotEmpty)
        .toList();
    final rows = l(t['statsRowList'])
        .map((e) => l(m(e)['quotaList']).map(s).toList())
        .where((r) => r.isNotEmpty)
        .toList();
    return {'headers': headers, 'rows': rows};
  }

  /// 球员详情：资料/赛季数据/逐场/生涯/投篮热区/荣誉
  static Future<Map<String, dynamic>> playerDetail(
    String playerId,
    String league, {
    String season = '',
  }) async {
    final lg = league.toUpperCase();
    final seasonQ = season.isEmpty ? '' : '&season=$season';
    final results = await Future.wait([
      _result('$_bball/playerPageHeadInfo?playerId=$playerId&leagueType=$lg')
          .catchError((_) => <String, dynamic>{}),
      _result('$_bball/player/leagueSeason?playerId=$playerId&leagueType=$lg')
          .catchError((_) => <String, dynamic>{}),
      _result(
        '$_bball/playerSeasonStats?competitionLeagueType=$lg&competitionType=$lg&playerId=$playerId$seasonQ',
      ).catchError((_) => <String, dynamic>{}),
      _result(
        '$_bball/playerAllMatchStats?playerId=$playerId&competitionType=$lg&competitionLeagueType=$lg$seasonQ',
      ).catchError((_) => <String, dynamic>{}),
      _result(
        '$_bball/playerAllSeasonStats?competitionLeagueType=$lg&competitionType=$lg&playerId=$playerId',
      ).catchError((_) => <String, dynamic>{}),
      _result(
        '$_bball/shootHotMap?playerId=$playerId&competitionType=$lg&competitionLeagueType=$lg$seasonQ',
      ).catchError((_) => <String, dynamic>{}),
      _result('$_bball/playerInfo?playerId=$playerId&leagueType=$lg')
          .catchError((_) => <String, dynamic>{}),
      _result(
        '$_bball/playerAwardList?playerId=$playerId&competitionType=$lg&competitionLeagueType=$lg',
      ).catchError((_) => <String, dynamic>{}),
      _result(
        '$_bball/news/v3/playerNewsById?cateGoryCode=basketball&playerId=$playerId&page=1',
      ).catchError((_) => <String, dynamic>{}),
      _result(
        '$_bball/playerInjuryList?leagueType=$lg&competitionType=$lg&playerId=$playerId',
      ).catchError((_) => <String, dynamic>{}),
    ]);
    final head = m((results[0] as Map<String, dynamic>)['player']);
    final info = results[6] as Map<String, dynamic>;
    final profile = {...head, ...info};
    var seasons = <String>[];
    var currentSeason = season;
    for (final e in l(
      (results[1] as Map<String, dynamic>)['leagueSeasonList'],
    )) {
      final o = m(e);
      if (s(o['league']).toUpperCase() == lg || seasons.isEmpty) {
        seasons =
            l(o['switchSeasonList']).map(s).where((x) => x.isNotEmpty).toList();
        if (currentSeason.isEmpty) currentSeason = s(o['currentSeason']);
        if (s(o['league']).toUpperCase() == lg) break;
      }
    }
    // 赛季数据指标（基础+进阶，常规赛优先）
    final metrics = <Map<String, String>>[];
    final dimMap = m((results[2] as Map<String, dynamic>)['dataDimensionMap']);
    for (final dk in ['basic', 'advanced', 'criticalMoment', 'hustle']) {
      final dv = m(dimMap[dk]);
      if (dv.isEmpty) continue;
      final stageMap = m(dv['competitionStagePackListMap']);
      final arr = l(stageMap['REGULAR'] ?? stageMap.values.firstOrNull);
      for (final e in arr) {
        final o = m(e);
        if (s(o['cnName']).isEmpty) continue;
        metrics.add({
          'group': s(dv['cnName']).isEmpty ? dk : s(dv['cnName']),
          'name': s(o['cnName']),
          'value': s(o['quota']),
          'rank': o['rank'] == null ? '' : '联盟第${s(o['rank'])}',
        });
      }
    }
    // 逐场
    var gameLog = <String, dynamic>{'headers': [], 'rows': []};
    for (final e in l(
      (results[3] as Map<String, dynamic>)['statsClassifyList'],
    )) {
      final t = _parseTable(m(e));
      if ((t['rows'] as List).isNotEmpty) {
        gameLog = t;
        if (s(m(e)['classify']) == 'REGULAR') break;
      }
    }
    // 生涯历年
    var career = <String, dynamic>{'headers': [], 'rows': []};
    final stageMap = m(
      (results[4] as Map<String, dynamic>)['competitionStageMap'],
    );
    final reg = m(stageMap['REGULAR'] ?? stageMap.values.firstOrNull);
    final classify = m(reg['statsClassifyMap']);
    final avg = m(classify['AVG'] ?? classify.values.firstOrNull);
    if (avg.isNotEmpty) career = _parseTable(avg);
    final zones =
        l((results[5] as Map<String, dynamic>)['shootAreaDTOList']).map((e) {
      final o = m(e);
      return {
        'area': s(o['areaId']),
        'fgs': s(o['fgs']),
        'fgm': s(o['fgm']),
        'fgp': s(o['fgp']),
        'color': s(o['color']),
        'level': s(o['level']),
      };
    }).toList();
    final awards = l((results[7] as Map<String, dynamic>)['awardSummaryList'])
        .map((e) {
          final o = m(e);
          final years = l(o['awardDetailList'])
              .map(
                (d) => s(m(d)['season']).isEmpty
                    ? s(m(d)['awardDate'])
                    : s(m(d)['season']),
              )
              .where((x) => x.isNotEmpty)
              .join('、');
          return {
            'name': s(o['awardDesc']),
            'count': s(o['awardCount']),
            'years': years,
          };
        })
        .where((x) => x['name']!.isNotEmpty)
        .toList();
    final headRoot = results[0] as Map<String, dynamic>;
    final news = l(m(results[8])['data'])
        .map((e) {
          final o = m(e);
          return {
            'tid': s(o['tid']),
            'title': s(o['title']).trim(),
            'img': normUrl(s(o['img'])),
            'replies': s(o['replies']),
            'lights': s(o['lights']),
            'time': s(o['publishTime']),
          };
        })
        .where((x) => x['tid']!.isNotEmpty && x['title']!.isNotEmpty)
        .toList();
    final injuries = l(m(results[9])['playerInjuryDTOList'])
        .map((e) {
          final o = m(e);
          return {
            'date': s(o['injuryDate'] ?? o['date'] ?? o['updateTime']),
            'detail': s(o['injuryDetail'] ?? o['detail'] ?? o['reason']),
            'part': s(o['injuryPart'] ?? o['part']),
            'status': s(o['injuryStatus'] ?? o['status'] ?? o['statusDesc']),
          };
        })
        .where((x) => x.values.any((v) => v.isNotEmpty))
        .toList();
    final teamHistory = l(profile['teamInfoList'])
        .map((e) {
          final o = m(e);
          return {
            'name': s(o['teamFullName']).isEmpty
                ? s(o['teamName'])
                : s(o['teamFullName']),
            'league': s(o['leagueType']),
            'logo': normUrl(s(o['logoLink'])),
          };
        })
        .where((x) => x['name']!.isNotEmpty)
        .toList();
    String pick(List<String> keys) {
      for (final k in keys) {
        final v = s(profile[k]);
        if (v.isNotEmpty && v != 'null' && v != '0') return v;
      }
      return '';
    }

    return {
      'name': pick(['name']),
      'alias': pick(['alias', 'nick']),
      'engName': pick(['eng_name']),
      'photo': portraitUrl(pick(['big_photo', 'photo', 'bigPhoto'])),
      'team': pick(['teamName']),
      'teamLogo': normUrl(pick(['teamLogoLink'])),
      'position': pick(['position']),
      'number': pick(['number']),
      'age': pick(['age']),
      'height': pick(['height']),
      'weight': pick(['weight']),
      'country': pick(['country']),
      'college': pick(['college_school']),
      'draft': [
        pick(['draft_year']),
        if (pick(['draftRound']).isNotEmpty) '第${pick(['draftRound'])}轮',
        if (pick(['draftPick']).isNotEmpty) '第${pick(['draftPick'])}顺位',
      ].where((x) => x.isNotEmpty).join(' '),
      'salary': pick(['salary']),
      'contract': pick(['contractDetails', 'cbaContractDetails']),
      'tagName': s(headRoot['tagName']),
      'tagThreadCount': s(headRoot['tagThreadCount']),
      'birth': pick(['birth_date']),
      'wingspan': pick(['wingspan']),
      'reach': pick(['standing_reach']),
      'native': pick(['nativePlace']),
      'highSchool': pick(['high_school']),
      'bio': pick(['info']),
      'news': news,
      'injuries': injuries,
      'teamHistory': teamHistory,
      'seasons': seasons,
      'season': currentSeason,
      'metrics': metrics,
      'gameLog': gameLog,
      'career': career,
      'zones': zones,
      'awards': awards,
    };
  }

  static Future<Map<String, dynamic>> userSpace(
    String uid, {
    int tab = 0,
    String maxTime = '0',
  }) async {
    Future<Map<String, dynamic>> fetchJson(String url) async {
      final r = await httpFetch('GET', url, headers: {
        'User-Agent':
            'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
        'Referer': 'https://my.hupu.com/',
        if (cookie.isNotEmpty) 'Cookie': cookie,
      });
      return m(jsonDecode(r.body));
    }

    final profileRoot = await fetchJson(
      'https://my.hupu.com/pcmapi/pc/space/v1/getUserInfo?euid=$uid',
    );
    final d = m(profileRoot['data']);
    final profile = {
      'name': s(d['nickname']),
      'avatar': normUrl(s(d['header'])),
      'level': s(d['bbsUserLevelDesc']),
      'follow': s(d['follow_count']),
      'fans': s(d['be_follow_count']),
      'posts': s(d['bbs_msg_count']),
      'replies': s(d['bbs_post_count']),
      'recommend': s(d['be_recommend_count']),
      'lights': s(d['be_light_count']),
      'location': s(d['location']),
      'reg': s(d['reg_time_str']),
    };
    if (tab == 0) {
      final root = await fetchJson(
        'https://my.hupu.com/pcmapi/pc/space/v1/getThreadList?euid=$uid&maxTime=$maxTime&page=1&pageSize=20',
      );
      final list = l(root['data']);
      final posts = list
          .map((e) {
            final o = m(e);
            return Post(
              s(o['tid']),
              s(o['title']),
              label: s(o['topic_name']),
              replies: i(o['replies']),
              lights: i(o['lights']),
            );
          })
          .where((x) => x.tid.isNotEmpty && x.title.isNotEmpty)
          .toList();
      final next = list.isEmpty ? '' : s(m(list.last)['create_time']);
      return {
        'profile': profile,
        'posts': posts,
        'replies': [],
        'next': posts.length >= 10 ? next : '',
      };
    }
    final root = await fetchJson(
      'https://my.hupu.com/pcmapi/pc/space/v1/getReplyList?euid=$uid&maxTime=$maxTime&page=1&pageSize=20',
    );
    final data = m(root['data']);
    final replies = l(data['replyWithQuoteDtoList'])
        .map((e) {
          final o = m(e);
          final post = m(o['post'] ?? o);
          return {
            'tid': s(o['tid'] ?? post['tid']),
            'title': s(o['title']),
            'content': stripHtml(s(post['content'] ?? o['content'])),
            'lights': s(o['lightNum']),
          };
        })
        .where((x) => x['content']!.isNotEmpty)
        .toList();
    return {
      'profile': profile,
      'posts': [],
      'replies': replies,
      'next': data['nextPage'] == true ? s(data['maxTime']) : '',
    };
  }
}
