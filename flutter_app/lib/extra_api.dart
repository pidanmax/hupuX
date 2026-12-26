// 补齐功能接口：发帖/图片上传/消息中心/回复/榜单/球队专区（对齐 Mac 版）
import 'dart:convert';
import 'dart:io';

import 'api.dart';
import 'crypto.dart';

const _desktopUA =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

class ExtraApi {

  static String get uid {
    for (final part in HupuApi.cookie.split(';')) {
      final p = part.trim();
      if (p.startsWith('u=')) {
        final v = Uri.decodeComponent(p.substring(2).replaceAll('+', ' '));
        return v.split('|').first;
      }
    }
    return '';
  }

  static bool get loggedIn => uid.isNotEmpty;

  static Future<String> _req(
    String method,
    String url, {
    Object? jsonBody,
    List<int>? bytes,
    Map<String, String> headers = const {},
    String referer = 'https://bbs.hupu.com/',
    String? origin,
  }) async {
    final r = await httpFetch(
      method,
      url,
      headers: {
        'User-Agent': _desktopUA,
        'Accept-Language': 'zh-CN,zh;q=0.9',
        'Referer': referer,
        if (origin != null) 'Origin': origin,
        if (HupuApi.cookie.isNotEmpty) 'Cookie': HupuApi.cookie,
        ...headers,
      },
      jsonBody: jsonBody,
      bytes: bytes,
      timeout: const Duration(seconds: 30),
    );
    return r.body;
  }

  static Future<Map<String, dynamic>> _getJson(
    String url, {
    String referer = 'https://my.hupu.com/',
  }) async {
    return m(jsonDecode(await _req('GET', url, referer: referer)));
  }

  // ---------- 消息中心 ----------
  static Map<String, dynamic> _parseWindowData(String html) {
    final start = html.indexOf('window.\$\$data=');
    if (start < 0) return {};
    final from = start + 'window.\$\$data='.length;
    final end = html.indexOf('</script>', from);
    if (end < 0) return {};
    var text = html.substring(from, end).trim();
    while (text.endsWith(';')) {
      text = text.substring(0, text.length - 1).trim();
    }
    try {
      return m(jsonDecode(text));
    } catch (_) {
      return {};
    }
  }

  static Map<String, String> _parseMessage(Map<String, dynamic> o, int tab) {
    if (tab == 3) {
      final post = m(o['post']);
      return {
        'type': s(o['type']),
        'uid': s(o['puid']),
        'user': s(post['username']),
        'avatar': normUrl(s(post['header'])),
        'content': stripHtml(s(post['content'])),
        'title': s(o['title']),
        'tid': s(o['operateId']),
        'pid': s(o['pid']),
        'time': s(o['updateTime']),
        'lights': s(o['lightNum']),
        'quote': '',
        'pics': '',
      };
    }
    final pics = l(o['pics'])
        .map((e) => normUrl(e is Map ? s(m(e)['url']) : s(e)))
        .where((x) => x.isNotEmpty)
        .join(',');
    return {
      'type': s(o['msgType']),
      'uid': s(o['puid']),
      'user': s(o['username']),
      'avatar': normUrl(s(o['headerUrl'])),
      'content': stripHtml(s(o['postContent'])),
      'title': s(o['threadTitle']),
      'tid': s(o['tid']),
      'pid': s(o['pid']),
      'time': s(o['publishTime']).isEmpty
          ? s(o['updateTime'])
          : s(o['publishTime']),
      'lights': '',
      'quote': stripHtml(s(o['quoteContent'])),
      'pics': pics,
    };
  }

  /// tab: 2 回复 / 1 @我 / 3 点亮
  static Future<(List<Map<String, String>>, String)> messages(
    int tab, {
    String pageStr = '',
  }) async {
    if (!loggedIn) throw Exception('请先登录');
    Map<String, dynamic> data;
    if (pageStr.isEmpty) {
      final html = await _req(
        'GET',
        'https://my.hupu.com/message?tabKey=$tab',
        referer: 'https://my.hupu.com/',
      );
      data = m(_parseWindowData(html)['data']);
    } else {
      final endpoint = tab == 1
          ? 'getMentionedRemindList'
          : tab == 3
          ? 'getLightRemindList'
          : 'getReplyRemindList';
      final param = tab == 1 ? 'plate=2' : 'plat=2';
      final root = await _getJson(
        'https://my.hupu.com/pcmapi/pc/space/v1/$endpoint?$param&pageStr=${Uri.encodeQueryComponent(pageStr)}',
      );
      if (i(root['code']) != 1) {
        throw Exception(s(root['msg']).isEmpty ? '消息加载失败' : s(root['msg']));
      }
      data = m(root['data']);
    }
    final items = [...l(data['newList']), ...l(data['hisList'])]
        .map((e) => _parseMessage(m(e), tab))
        .where((x) => x['content']!.isNotEmpty || x['title']!.isNotEmpty)
        .toList();
    final next = data['hasNextPage'] == true ? s(data['pageStr']) : '';
    return (items, next);
  }

  static Future<int> unreadCount() async {
    if (!loggedIn) return 0;
    try {
      final html = await _req(
        'GET',
        'https://my.hupu.com/message?tabKey=1',
        referer: 'https://my.hupu.com/',
      );
      final root = _parseWindowData(html);
      var total = 0;
      for (final e in l(m(root['redDot'])['schema_list'])) {
        total += i(m(e)['unread_count']);
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  static Future<Map<String, String>> myProfile() async {
    if (!loggedIn) return {};
    final root = await _getJson(
      'https://my.hupu.com/pcmapi/pc/space/v1/getUserInfo?euid=$uid',
    );
    final d = m(root['data']);
    return {
      'name': s(d['nickname']),
      'avatar': normUrl(s(d['header'])),
      'level': s(d['bbsUserLevelDesc']),
      'follow': s(d['follow_count']),
      'fans': s(d['be_follow_count']),
      'posts': s(d['bbs_msg_count']),
      'replies': s(d['bbs_post_count']),
    };
  }

  // ---------- 图片上传（HSS 凭证 + OSS 直传，对齐 Mac HupuUploader） ----------
  static (int, int) imageSize(List<int> b) {
    try {
      if (b.length > 24 && b[0] == 0x89) {
        int be(int o) =>
            (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
        return (be(16), be(20));
      }
      if (b.length > 10 && b[0] == 0x47) {
        return (b[6] | (b[7] << 8), b[8] | (b[9] << 8));
      }
      if (b.length > 4 && b[0] == 0xFF && b[1] == 0xD8) {
        var o = 2;
        while (o + 9 < b.length) {
          if (b[o] != 0xFF) break;
          final marker = b[o + 1];
          final len = (b[o + 2] << 8) | b[o + 3];
          if (marker >= 0xC0 && marker <= 0xCF && marker != 0xC4) {
            return ((b[o + 7] << 8) | b[o + 8], (b[o + 5] << 8) | b[o + 6]);
          }
          o += 2 + len;
        }
      }
      if (b.length > 30 && b[0] == 0x52) {
        // WebP VP8X
        if (String.fromCharCodes(b.sublist(12, 16)) == 'VP8X') {
          int le24(int o) => b[o] | (b[o + 1] << 8) | (b[o + 2] << 16);
          return (le24(24) + 1, le24(27) + 1);
        }
      }
    } catch (_) {}
    return (0, 0);
  }

  static Future<String> uploadImage(
    List<int> bytes, {
    bool reply = false,
  }) async {
    if (!loggedIn) throw Exception('请先登录');
    if (bytes.isEmpty) throw Exception('图片为空');
    final ext = bytes[0] == 0x89
        ? 'png'
        : bytes[0] == 0x47
        ? 'gif'
        : bytes[0] == 0x52
        ? 'webp'
        : 'jpeg';
    final hash = md5Hex(bytes);
    final (w, h) = imageSize(bytes);
    const base = 'https://hss.hupu.com/kaleido/hss';
    const appId = 'sHCGmnf6Q22giqt5BD8dvZY8lB4=';
    const sk = 'tsB7gwSsXPo9UTtSYFcPdtfckis=';
    final module = reply ? 'reply-oss' : 'editor-oss';
    final path = reply ? '/reply' : '/editor';
    final ts = '${DateTime.now().millisecondsSinceEpoch}';
    final signParams = {
      'action': '1',
      'appId': appId,
      'extension': ext,
      'fileHash': hash,
      'module': module,
      'path': path,
      'timestamp': ts,
    };
    final keys = signParams.keys.toList()..sort();
    final signText = keys.map((k) => '$k=${signParams[k]}').join('&');
    final sign = hmacSha1Base64(
      sk,
      signText,
    ).replaceAll('+', '-').replaceAll('/', '_');
    final query =
        {...signParams, 'hss_sign': sign, 'width': '$w', 'height': '$h'}.entries
            .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
            .join('&');
    final credRoot = await _getJson(
      '$base/app/file/credentials?$query',
      referer: 'https://bbs.hupu.com/',
    );
    if (s(credRoot['code']) != '0') {
      throw Exception(
        s(credRoot['msg']).isEmpty ? '取上传凭证失败' : s(credRoot['msg']),
      );
    }
    final data = m(credRoot['data']);
    if (s(data['status']) != 'processing') {
      final src = s(data['fileSrc']);
      if (src.isNotEmpty) return normUrl(src);
    }
    final objectKey = s(data['objectKey']);
    final bucket = s(data['bucket']);
    final accessKey = s(data['accessKey']);
    final secretKey = s(data['secretKey']);
    final token = s(data['token']);
    final region = s(data['region']).isEmpty
        ? 'oss-cn-hangzhou'
        : s(data['region']);
    if (objectKey.isEmpty || bucket.isEmpty) throw Exception('上传凭证不完整');
    final contentType = 'image/$ext';
    final date = HttpDate.format(DateTime.now().toUtc());
    final stringToSign =
        'PUT\n\n$contentType\n$date\nx-oss-security-token:$token\n/$bucket/$objectKey';
    final auth = 'OSS $accessKey:${hmacSha1Base64(secretKey, stringToSign)}';
    final req = await transportClient().putUrl(
      Uri.parse('https://$bucket.$region.aliyuncs.com/$objectKey'),
    );
    req.headers.set('Date', date);
    req.headers.set('x-oss-security-token', token);
    req.headers.set('Authorization', auth);
    req.headers.contentType = ContentType.parse(contentType);
    req.add(bytes);
    final resp = await req.close().timeout(const Duration(seconds: 60));
    await resp.drain<void>();
    if (resp.statusCode != 200) {
      throw Exception('图片上传失败（${resp.statusCode}）');
    }
    final statusRoot = m(
      jsonDecode(
        await _req(
          'POST',
          '$base/uploadStatus',
          jsonBody: {'fileHash': hash},
          referer: 'https://bbs.hupu.com/',
          origin: 'https://bbs.hupu.com',
        ),
      ),
    );
    final src = s(m(statusRoot['data'])['fileSrc']);
    if (src.isEmpty) throw Exception('图片上传后取地址失败');
    return normUrl(src);
  }

  // ---------- 发帖 / 回复 ----------
  static Future<String> createThread(
    int topicId,
    String title,
    String content,
    List<String> imageUrls,
  ) async {
    if (!loggedIn) throw Exception('请先登录');
    final imageHtml = imageUrls.map((u) => '<img src="$u" />').join();
    final root = m(
      jsonDecode(
        await _req(
          'POST',
          'https://bbs.hupu.com/pcmapi/pc/bbs/v1/createThread',
          jsonBody: {
            'title': title.trim(),
            'content': content + imageHtml,
            'topicId': topicId,
            'fid': 0,
          },
          referer: 'https://bbs.hupu.com/newpost?tabkey=1',
          origin: 'https://bbs.hupu.com',
        ),
      ),
    );
    if (i(root['code']) != 1) {
      throw Exception(s(root['msg']).isEmpty ? '发帖失败' : s(root['msg']));
    }
    return s(m(root['data'])['tid']);
  }

  // ---------- 帖子回复 / 楼中楼 / 点亮 ----------
  static Map<String, String> parseComment(Map<String, dynamic> o) {
    final user = m(o['user'] ?? o['author']);
    final quote = m(o['quote']);
    return {
      'pid': s(o['pid']),
      'user': s(user['username'] ?? user['puname']),
      'uid': s(user['puid'] ?? user['uid']),
      'avatar': normUrl(s(user['header'])),
      'content': stripHtml(s(o['content'])),
      'images': <String>[
        ...RegExp(r'<img[^>]+(?:src|data-src)="([^"]+)"')
            .allMatches(s(o['content']))
            .map((x) => normUrl(x.group(1)!)),
        ...l(o['images']).map((x) => normUrl(s(m(x)['url'] ?? x))),
      ].where((x) => x.startsWith('http')).toSet().join('|'),
      'lights': s(
        o['allLightCount'] ?? o['lights'] ?? o['light'] ?? o['count'],
      ),
      'replies': s(o['replies'] ?? o['replyNum']),
      'time': s(o['createDt'] ?? user['createDt'] ?? o['createdAtFormat']),
      'quoteUser': s(quote['username'] ?? m(quote['user'])['username']),
      'quoteContent': stripHtml(s(quote['content'])),
      'quotePid': s(quote['pid']),
      'isAuthor':
          (o['lz'] == true || i(o['is_lz']) == 1 || o['isStarter'] == true)
          ? '1'
          : '',
    };
  }

  static Future<(List<Map<String, String>>, bool)> replyList(
    String tid, {
    int page = 2,
  }) async {
    final body = await HupuApi.get(
      'https://m.hupu.com/api/v2/reply/list/$tid?page=$page',
    );
    final data = m(m(jsonDecode(body))['data']);
    final list = l(data['list'])
        .map((e) => parseComment(m(e)))
        .where((c) => c['pid']!.isNotEmpty && c['content']!.isNotEmpty)
        .toList();
    return (list, i(data['current']) < i(data['total']));
  }

  static Future<List<Map<String, String>>> subReplies(
    String tid,
    String parentPid,
  ) async {
    final out = <Map<String, String>>[];
    var maxPid = '';
    for (var n = 0; n < 15; n++) {
      final url =
          'https://m.hupu.com/api/v2/bbs-reply-detail/$tid-$parentPid${maxPid.isEmpty ? '' : '?maxpid=$maxPid'}';
      final body = await HupuApi.get(url);
      final data = m(m(jsonDecode(body))['data']);
      final replies = l(data['replies']);
      if (replies.isEmpty) break;
      final page = replies
          .map((e) => parseComment(m(e)))
          .where((c) => c['pid']!.isNotEmpty && c['content']!.isNotEmpty)
          .toList();
      out.addAll(page);
      final last = page.isEmpty ? '' : page.last['pid']!;
      if (i(data['nextPage']) == 0 || last.isEmpty || last == maxPid) break;
      maxPid = last;
    }
    return out;
  }

  /// 桌面版帖子页取 fid/topicId（回复/点亮需要）
  static Future<(String, String)> postMeta(String tid) async {
    try {
      final html = await _req('GET', 'https://bbs.hupu.com/$tid.html');
      final pp = HupuApi.nextData(html);
      final thread = m(m(pp['detail'])['thread']);
      return (s(thread['fid']), s(thread['topicId']));
    } catch (_) {
      return ('', '');
    }
  }

  static Future<void> createReply(
    String tid,
    String fid,
    String topicId,
    String quoteId,
    String content,
  ) async {
    if (!loggedIn) throw Exception('请先登录');
    final root = m(
      jsonDecode(
        await _req(
          'POST',
          'https://bbs.hupu.com/pcmapi/pc/bbs/v1/createReply',
          jsonBody: {
            'tid': int.tryParse(tid) ?? 0,
            'fid': int.tryParse(fid) ?? 0,
            'topicId': int.tryParse(topicId) ?? 0,
            'quoteId': int.tryParse(quoteId) ?? 0,
            'content': content,
            'shumeiId': '',
            'deviceid': '',
          },
          referer: 'https://bbs.hupu.com/$tid.html',
          origin: 'https://bbs.hupu.com',
        ),
      ),
    );
    final code = i(root['code']);
    if (code != 1 && code != 200) {
      throw Exception(s(root['msg']).isEmpty ? '回复失败' : s(root['msg']));
    }
  }

  static Future<void> lightReply(
    String tid,
    String pid,
    String puid,
    String fid,
    bool on,
  ) async {
    if (!loggedIn) throw Exception('请先登录');
    final root = m(
      jsonDecode(
        await _req(
          'POST',
          'https://bbs.hupu.com/pcmapi/pc/bbs/v1/reply/${on ? 'light' : 'cancelLight'}',
          jsonBody: {
            'pid': int.tryParse(pid) ?? 0,
            'tid': int.tryParse(tid) ?? 0,
            'puid': int.tryParse(puid) ?? 0,
            'fid': int.tryParse(fid) ?? 0,
            'deviceId': '',
          },
          referer: 'https://bbs.hupu.com/$tid.html',
          origin: 'https://bbs.hupu.com',
        ),
      ),
    );
    final code = i(root['code']);
    if (code != 1 && code != 5003) {
      throw Exception(s(root['msg']).isEmpty ? '点亮失败' : s(root['msg']));
    }
  }

  /// 帖子点赞（推荐/取消推荐，对齐 Mac 版 recommendThread）
  static Future<void> recommendThread(String tid, String fid, bool on) async {
    if (!loggedIn) throw Exception('请先登录');
    final root = m(
      jsonDecode(
        await _req(
          'POST',
          'https://bbs.hupu.com/pcmapi/pc/bbs/v1/thread/recommend',
          jsonBody: {
            'tid': int.tryParse(tid) ?? 0,
            'fid': int.tryParse(fid) ?? 0,
            'recommendStatus': on ? 1 : 0,
          },
          referer: 'https://bbs.hupu.com/$tid.html',
          origin: 'https://bbs.hupu.com',
        ),
      ),
    );
    final code = i(root['code']);
    if (code != 1 && code != 200) {
      throw Exception(s(root['msg']).isEmpty ? '点赞失败' : s(root['msg']));
    }
  }

  // ---------- 联赛榜单（44 联赛，对齐 Mac LeagueFeeds/LeagueData） ----------
  // (id, 名称, 懂球帝 dataID, 分类)
  static const leagues = <(String, String, int, String)>[
    ('nba', 'NBA', 0, '篮球'),
    ('cba', 'CBA', 235, '篮球'),
    ('epl', '英超', 1, '足球'),
    ('chlg', '欧冠', 5, '足球'),
    ('spain', '西甲', 3, '足球'),
    ('italy', '意甲', 2, '足球'),
    ('germany', '德甲', 4, '足球'),
    ('france', '法甲', 10, '足球'),
    ('csl', '中超', 231, '足球'),
    ('worldcup', '世界杯', 9, '足球'),
    ('asiacup', '男篮亚洲杯', 233408, '篮球'),
    ('asianFootball', '足球亚洲杯', 28, '足球'),
    ('lol', '英雄联盟', 0, '电竞'),
    ('lpl', 'LPL', 0, '电竞'),
    ('lck', 'LCK', 0, '电竞'),
    ('kog', '王者荣耀', 0, '电竞'),
    ('pubg', '绝地求生', 0, '电竞'),
    ('val', '无畏契约', 0, '电竞'),
    ('tennis', '网球', 0, '网球'),
    ('wnba', 'WNBA', 233458, '篮球'),
    ('cuba', 'CUBAL', 0, '篮球'),
    ('wcba', 'WCBA', 233454, '篮球'),
    ('europa', '欧联', 6, '足球'),
    ('acl', '亚冠精英', 7, '足球'),
    ('chinaLeague', '中甲', 24, '足球'),
    ('netherlands', '荷甲', 16, '足球'),
    ('portugal', '葡超', 17, '足球'),
    ('saudi', '沙特联', 83, '足球'),
    ('mls', '美职联', 26, '足球'),
    ('cs2', 'CS2', 0, '电竞'),
    ('nfl', 'NFL', 0, '橄榄球'),
    ('mlb', 'MLB', 0, '棒球'),
    ('nbl', '中国 NBL', 233463, '篮球'),
    ('nblAustralia', '澳洲 NBL', 233384, '篮球'),
    ('ncaa', 'NCAA 男篮', 0, '篮球'),
    ('fiba', '男篮世界杯', 210, '篮球'),
    ('fibaWomen', '女篮世界杯', 233409, '篮球'),
    ('fibaAsiaQualifying', '男篮世亚预', 233370, '篮球'),
    ('brazil', '巴甲', 20, '足球'),
    ('argentina', '阿超', 21, '足球'),
    ('leagueTwo', '中乙', 25, '足球'),
    ('championship', '英冠', 12, '足球'),
    ('euro', '欧洲杯', 46, '足球'),
  ];

  static Future<String> _publicGet(String url) async {
    final r = await httpFetch('GET', url, headers: {
      'User-Agent':
          'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1',
      'Accept-Language': 'zh-CN,zh;q=0.9',
    });
    if (r.status < 200 || r.status > 299) {
      throw Exception('数据加载失败（${r.status}）');
    }
    return r.body;
  }

  static Map<String, dynamic> _group(
    String title,
    List<String> columns,
    List<Map<String, dynamic>> rows,
  ) => {'title': title, 'columns': columns, 'rows': rows};

  static Map<String, dynamic> _row(
    String rank,
    String name,
    List<String> values, {
    String logo = '',
    String teamId = '',
  }) => {
    'rank': rank,
    'name': name,
    'logo': normUrl(logo),
    'values': values,
    'teamId': teamId,
  };

  static Map<String, dynamic> _dongqiudiStore(String html, int id) {
    const marker = 'window.__INITIAL_STATE__=';
    final start = html.indexOf(marker);
    if (start < 0) throw Exception('赛事数据加载失败');
    final from = start + marker.length;
    var end = html.indexOf('</script>', from);
    if (end < 0) throw Exception('赛事数据加载失败');
    final semi = html.indexOf(';(function', from);
    if (semi > 0 && semi < end) end = semi;
    var raw = html.substring(from, end).trim();
    while (raw.endsWith(';')) {
      raw = raw.substring(0, raw.length - 1).trim();
    }
    final root = m(jsonDecode(raw));
    final store = m(root['statListStore']);
    if (s(m(store['statInfo'])['id']) != '$id') {
      throw Exception('赛事数据加载失败');
    }
    return store;
  }

  static Map<String, dynamic> _footballGroup(
    String title,
    List<dynamic> teams,
  ) {
    final rows = <Map<String, dynamic>>[];
    for (final e in teams) {
      final o = m(e);
      if (s(o['team_name']).isEmpty || s(o['rank']).isEmpty) continue;
      final results = [
        s(o['matches_won']),
        s(o['matches_draw']),
        s(o['matches_lost']),
      ].join('/');
      final scored = int.tryParse(s(o['goals_pro']));
      final conceded = int.tryParse(s(o['goals_against']));
      rows.add(
        _row(s(o['rank']), s(o['team_name']), [
          s(o['matches_total']),
          results,
          '${s(o['goals_pro'])}/${s(o['goals_against'])}',
          (scored != null && conceded != null) ? '${scored - conceded}' : '–',
          s(o['points']),
        ], logo: s(o['team_logo'])),
      );
    }
    return _group(title, ['赛', '胜/平/负', '进/失', '净胜', '积分'], rows);
  }

  static Future<Map<String, dynamic>> _dongqiudiStandings(int id) async {
    final html = await _publicGet(
      'https://m.dongqiudi.com/stat/$id/rankingTeam',
    );
    final store = _dongqiudiStore(html, id);
    final season = s(m(m(store['statInfo'])['season'])['title']);
    final stages = l(store['statListFull']);
    final multi =
        stages
            .where(
              (e) => [
                'team_point_ranking_regular',
                'team_point_ranking_group',
                'ranking_template_common',
              ].contains(s(m(e)['template'])),
            )
            .length >
        1;
    final groups = <Map<String, dynamic>>[];
    for (final e in stages) {
      final stage = m(e);
      final content = m(stage['content']);
      String title(String label) {
        final name = s(content['name']);
        if (label.isEmpty) return name;
        return multi && name.isNotEmpty ? '$name · $label' : label;
      }

      final items = l(content['data']);
      switch (s(stage['template'])) {
        case 'team_point_ranking_regular':
          groups.add(_footballGroup(s(content['name']), items));
        case 'team_point_ranking_group':
          for (final g in items) {
            groups.add(_footballGroup(title(s(m(g)['name'])), l(m(g)['data'])));
          }
        case 'ranking_template_common':
          for (final g in items) {
            final group = m(g);
            final labels = l(group['header'])
                .skip(1)
                .map((x) => s(m(x)['value']))
                .toList();
            final rows = <Map<String, dynamic>>[];
            for (final r in l(group['list'])) {
              final cells = l(m(r)['data']);
              if (cells.length != labels.length + 2 || labels.isEmpty) {
                continue;
              }
              if (s(m(cells[1])['value']).isEmpty) continue;
              rows.add(
                _row(
                  s(m(cells[0])['value']),
                  s(m(cells[1])['value']),
                  cells.skip(2).map((x) => s(m(x)['value'])).toList(),
                  logo: s(m(cells[1])['logo']),
                ),
              );
            }
            groups.add(_group(title(s(group['title'])), labels, rows));
          }
      }
    }
    groups.removeWhere((g) => (g['rows'] as List).isEmpty);
    if (groups.isEmpty) throw Exception('此赛事暂未公布数据');
    return {
      'source': ['懂球帝', season].where((x) => x.isNotEmpty).join(' · '),
      'groups': groups,
    };
  }

  static Future<Map<String, dynamic>> _hupuBasketballStandings(
    String league,
  ) async {
    final pp = HupuApi.nextData(
      await _publicGet('https://m.hupu.com/$league/team-rank'),
    );
    final groups = <Map<String, dynamic>>[];
    for (final e in l(pp['standingDatas'])) {
      final g = m(e);
      final rows = <Map<String, dynamic>>[];
      final data = l(g['data']);
      for (var idx = 0; idx < data.length; idx++) {
        final r = m(data[idx]);
        final name = s(r['teamShortName']).isEmpty
            ? s(r['teamName'])
            : s(r['teamShortName']);
        if (name.isEmpty) continue;
        rows.add(
          _row(
            s(r['rank']).isEmpty ? '${idx + 1}' : s(r['rank']),
            name,
            [
              '${s(r['won'])}/${s(r['lost'])}',
              s(r['winRate']).isEmpty ? '–' : s(r['winRate']),
              s(r['gb']).isEmpty ? '–' : s(r['gb']),
              s(r['strkDesc']),
            ],
            logo: s(r['logoLink']),
            teamId: s(r['teamId']),
          ),
        );
      }
      if (rows.isNotEmpty) {
        groups.add(
          _group(s(g['name']).isEmpty ? s(g['title']) : s(g['name']), [
            '胜/负',
            '胜率',
            '胜差',
            '近况',
          ], rows),
        );
      }
    }
    if (groups.isEmpty) throw Exception('此赛事暂未公布数据');
    return {'source': '虎扑', 'groups': groups};
  }

  static String _espnPath(String league) => league == 'nfl'
      ? 'football/nfl'
      : league == 'ncaa'
      ? 'basketball/mens-college-basketball'
      : 'baseball/mlb';

  static Future<Map<String, dynamic>> _espnStandings(String league) async {
    final root = m(
      jsonDecode(
        await _publicGet(
          'https://site.api.espn.com/apis/v2/sports/${_espnPath(league)}/standings',
        ),
      ),
    );
    const names = {
      'American Football Conference': '美联 AFC',
      'National Football Conference': '国联 NFC',
      'American League': '美联 AL',
      'National League': '国联 NL',
    };
    final groups = <Map<String, dynamic>>[];
    for (final e in l(root['children'])) {
      final group = m(e);
      final teams = <(String, String, Map<String, String>)>[];
      for (final entry in l(m(group['standings'])['entries'])) {
        final en = m(entry);
        final team = m(en['team']);
        final stats = <String, String>{};
        for (final cell in l(en['stats'])) {
          stats.putIfAbsent(
            s(m(cell)['name']),
            () => s(m(cell)['displayValue']),
          );
        }
        if (s(team['shortDisplayName']).isEmpty || !stats.containsKey('wins')) {
          continue;
        }
        final logos = l(team['logos']);
        teams.add((
          s(team['shortDisplayName']),
          logos.isEmpty ? '' : s(m(logos.first)['href']),
          stats,
        ));
      }
      if (teams.isEmpty) continue;
      teams.sort(
        (a, b) => (double.tryParse(b.$3['winPercent'] ?? '') ?? 0).compareTo(
          double.tryParse(a.$3['winPercent'] ?? '') ?? 0,
        ),
      );
      final rows = <Map<String, dynamic>>[];
      for (var idx = 0; idx < teams.length; idx++) {
        final (name, logo, stats) = teams[idx];
        final keys = league == 'nfl'
            ? ['wins', 'losses', 'ties']
            : ['wins', 'losses'];
        rows.add(
          _row('${idx + 1}', name, [
            keys.map((k) => stats[k] ?? '–').join('/'),
            stats['pointDifferential'] ?? '–',
            stats['winPercent'] ?? '–',
          ], logo: logo),
        );
      }
      final title = league == 'ncaa' ? s(group['shortName']) : s(group['name']);
      groups.add(
        _group(names[title] ?? title, [
          league == 'nfl' ? '胜/负/平' : '胜/负',
          '净胜',
          '胜率',
        ], rows),
      );
    }
    if (groups.isEmpty) throw Exception('此赛事暂未公布数据');
    return {'source': 'ESPN', 'groups': groups};
  }

  static String _plainHtml(String html) =>
      stripHtml(html).replaceAll(RegExp(r'\s+'), ' ').trim();

  static List<String> _htmlTables(String html) => RegExp(
    r'<table\b[^>]*>(.*?)</table>',
    dotAll: true,
    caseSensitive: false,
  ).allMatches(html).map((x) => x.group(1)!).toList();

  static List<List<String>> _tableCells(String table) =>
      RegExp(r'<tr\b[^>]*>(.*?)</tr>', dotAll: true, caseSensitive: false)
          .allMatches(table)
          .map(
            (r) => RegExp(
              r'<td\b[^>]*>(.*?)</td>',
              dotAll: true,
              caseSensitive: false,
            ).allMatches(r.group(1)!).map((c) => c.group(1)!).toList(),
          )
          .where((r) => r.isNotEmpty)
          .toList();

  static Future<Map<String, dynamic>> _esportsStandings(
    String league,
    String label,
  ) async {
    if (league == 'lpl' || league == 'lck') {
      final html = await _publicGet(
        'https://leggends.lol/zh/competitions/$league/',
      );
      final groups = <Map<String, dynamic>>[];
      for (final table in _htmlTables(html)) {
        final caption = _plainHtml(
          RegExp(
                r'<caption\b[^>]*>(.*?)</caption>',
                dotAll: true,
                caseSensitive: false,
              ).firstMatch(table)?.group(1) ??
              '',
        );
        if (!caption.contains('积分榜') || !caption.contains(label)) continue;
        final rows = <Map<String, dynamic>>[];
        for (final cells in _tableCells(table)) {
          final plain = cells.map(_plainHtml).toList();
          if (plain.length != 6 ||
              int.tryParse(plain[0]) == null ||
              !plain[3].contains('%')) {
            continue;
          }
          rows.add(_row(plain[0], plain[1].split(' ').first, plain.sublist(2)));
        }
        if (rows.isNotEmpty) {
          groups.add(
            _group(caption.replaceAll('积分榜 · ', ''), [
              '大场',
              '胜率',
              '小局',
              '近况',
            ], rows),
          );
        }
      }
      if (groups.isEmpty) throw Exception('此赛事暂未公布数据');
      return {'source': 'LEGGENDS', 'groups': groups};
    }
    if (league == 'lol' || league == 'val') {
      final domain = league == 'lol' ? 'lolesports.com' : 'valorantesports.com';
      final html = await _publicGet('https://$domain/en-US/gpr');
      for (final table in _htmlTables(html)) {
        if (!table.contains('Power Score')) continue;
        final rows = <Map<String, dynamic>>[];
        for (final cells in _tableCells(table)) {
          if (cells.length < 4) continue;
          final rank = _plainHtml(cells[0]).split(' ').first;
          if (int.tryParse(rank) == null) continue;
          final names = RegExp(
            r'<p\b[^>]*>(.*?)</p>',
            dotAll: true,
            caseSensitive: false,
          ).allMatches(cells[1]).map((x) => _plainHtml(x.group(1)!)).toList();
          if (names.length < 3 || names[1].isEmpty) continue;
          rows.add(
            _row(rank, names[1], [
              names.last,
              _plainHtml(cells[3]).split('(').first.replaceAll(' ', ''),
              _plainHtml(cells[2]).replaceAll(' pts', ''),
            ]),
          );
        }
        if (rows.isNotEmpty) {
          return {
            'source': 'Riot Games',
            'groups': [
              _group('全球战力排名 · GPR', ['赛区', '胜负', '战力分'], rows),
            ],
          };
        }
      }
      throw Exception('此赛事暂未公布数据');
    }
    if (league == 'pubg') {
      const root = 'https://cn.pubgesports.com/esports';
      final page = await _publicGet(root);
      final tournament = RegExp(r'href="/esports/tournament/([a-z0-9-]+)"')
          .firstMatch(page)
          ?.group(1);
      if (tournament == null) throw Exception('此赛事暂未公布数据');
      final stats = await _publicGet(
        '$root/tournament/$tournament/stats?scope=finals',
      );
      for (final table in _htmlTables(stats)) {
        if (!table.contains('排名分') || !table.contains('总分')) continue;
        final rows = <Map<String, dynamic>>[];
        for (final cells in _tableCells(table)) {
          final plain = cells.map(_plainHtml).toList();
          if (plain.length != 5 || int.tryParse(plain[0]) == null) continue;
          rows.add(_row(plain[0], plain[1], plain.sublist(2)));
        }
        if (rows.isNotEmpty) {
          return {
            'source': 'PUBG 赛事中心',
            'groups': [
              _group('${tournament.toUpperCase().replaceAll('-', ' ')} 总决赛', [
                '淘汰',
                '排名分',
                '总分',
              ], rows),
            ],
          };
        }
      }
      throw Exception('此赛事暂未公布数据');
    }
    throw Exception('此赛事暂未公布数据');
  }

  static Future<Map<String, dynamic>> _cs2Standings() async {
    const repo = 'ValveSoftware/counter-strike_regional_standings';
    final year = DateTime.now().year;
    for (final y in [year, year - 1]) {
      try {
        final index = await _publicGet(
          'https://api.github.com/repos/$repo/contents/live/$y',
        );
        final names =
            (jsonDecode(index) as List)
                .map((e) => s(m(e)['name']))
                .where(
                  (n) =>
                      RegExp(r'^standings_global_\d{4}_\d{2}_\d{2}\.md$')
                          .hasMatch(n),
                )
                .toList()
              ..sort();
        if (names.isEmpty) continue;
        final name = names.last;
        final md = await _publicGet(
          'https://raw.githubusercontent.com/$repo/main/live/$y/$name',
        );
        final rows = <Map<String, dynamic>>[];
        for (final line in md.split('\n')) {
          final cells = line.split('|').map((x) => x.trim()).toList();
          if (cells.length < 3 ||
              int.tryParse(cells[0]) == null ||
              int.tryParse(cells[1]) == null) {
            continue;
          }
          rows.add(_row(cells[0], cells[2], [cells[1]]));
        }
        if (rows.isEmpty) continue;
        final date = name
            .replaceFirst('standings_global_', '')
            .replaceAll('.md', '')
            .replaceAll('_', '-');
        return {
          'source': 'Valve · $date',
          'groups': [
            _group('全球排名 VRS', ['积分'], rows),
          ],
        };
      } catch (_) {}
    }
    throw Exception('此赛事暂未公布数据');
  }

  static Future<Map<String, dynamic>> _tennisStandings() async {
    final groups = <Map<String, dynamic>>[];
    for (final tour in ['ATP', 'WTA']) {
      try {
        final root = m(
          jsonDecode(
            await _publicGet(
              'https://site.api.espn.com/apis/site/v2/sports/tennis/${tour.toLowerCase()}/rankings',
            ),
          ),
        );
        for (final e in l(root['rankings'])) {
          final result = m(e);
          if (s(result['name']) != tour) continue;
          final rows = <Map<String, dynamic>>[];
          for (final r in l(result['ranks'])) {
            final name = s(m(m(r)['athlete'])['displayName']);
            if (name.isEmpty) continue;
            rows.add(
              _row(s(m(r)['current']), name, [
                s(m(r)['previous']),
                s(m(r)['points']),
              ]),
            );
          }
          if (rows.isNotEmpty) {
            groups.add(
              _group(
                '$tour 单打 · ${s(result['update']).substring(0, s(result['update']).length >= 10 ? 10 : s(result['update']).length)}',
                ['上期', '积分'],
                rows,
              ),
            );
          }
        }
      } catch (_) {}
    }
    if (groups.isEmpty) throw Exception('此赛事暂未公布数据');
    return {'source': 'ESPN', 'groups': groups};
  }

  static Future<Map<String, dynamic>> _computedStandings(String league) async {
    final days = await HupuApi.schedule(league == 'cuba' ? 'cuba' : 'kog');
    final games = <Map<String, dynamic>>[];
    for (final day in days) {
      for (final match in day.$2) {
        if (match.sides.length != 2) continue;
        final a = int.tryParse(match.sides[0]['score'] ?? '');
        final b = int.tryParse(match.sides[1]['score'] ?? '');
        if (a == null || b == null || a == b) continue;
        if (!match.statusDesc.contains('结束') &&
            !match.statusDesc.contains('完')) {
          continue;
        }
        games.add({
          'stage': match.competition,
          'year': match.date.length >= 4 ? match.date.substring(0, 4) : '',
          'aName': match.sides[0]['name'],
          'aLogo': match.sides[0]['logo'],
          'aScore': a,
          'bName': match.sides[1]['name'],
          'bLogo': match.sides[1]['logo'],
          'bScore': b,
        });
      }
    }
    if (league == 'cuba') {
      final finals = games.where((g) => g['stage'] == 'CUBAL决赛').toList()
        ..sort((a, b) => s(b['year']).compareTo(s(a['year'])));
      if (finals.isEmpty) throw Exception('此赛事暂未公布数据');
      final finalGame = finals.first;
      final bronze = games.where(
        (g) => g['stage'] == 'CUBAL季军赛' && g['year'] == finalGame['year'],
      );
      final rows = <Map<String, dynamic>>[];
      for (final g in [finalGame, ...bronze.take(1)]) {
        final aWin = (g['aScore'] as int) > (g['bScore'] as int);
        final winner = aWin ? 'a' : 'b';
        final loser = aWin ? 'b' : 'a';
        for (final side in [winner, loser]) {
          final other = side == 'a' ? 'b' : 'a';
          rows.add(
            _row('${rows.length + 1}', s(g['${side}Name']), [
              g['stage'] == 'CUBAL决赛' ? '决赛' : '季军赛',
              '${g['${side}Score']}–${g['${other}Score']}',
            ], logo: s(g['${side}Logo'])),
          );
        }
      }
      return {
        'source': '虎扑赛果 · ${finalGame['year']}',
        'groups': [
          _group('全国赛 · 最终排位', ['场次', '比分'], rows),
        ],
      };
    }
    // KPL 擂台赛现算
    final stage = games.where((g) => g['stage'] == 'KPL年度总决赛擂台赛').toList();
    if (stage.isEmpty) throw Exception('此赛事暂未公布数据');
    final year = stage
        .map((g) => s(g['year']))
        .reduce((a, b) => a.compareTo(b) > 0 ? a : b);
    final current = stage.where((g) => g['year'] == year).toList();
    bool aWin(Map<String, dynamic> g) =>
        (g['aScore'] as int) > (g['bScore'] as int);
    final regular = current
        .where((g) => (aWin(g) ? g['aScore'] : g['bScore']) == 3)
        .toList();
    final master = regular.map((g) => s(g['aName'])).toSet();
    final elite = regular.map((g) => s(g['bName'])).toSet();
    if (regular.isEmpty || master.intersection(elite).isNotEmpty) {
      throw Exception('此赛事暂未公布数据');
    }
    final records = <String, Map<String, dynamic>>{};
    Map<String, dynamic> rec(String name, String logo) => records.putIfAbsent(
      name,
      () => {
        'name': name,
        'logo': logo,
        'wins': 0,
        'losses': 0,
        'margin': 0,
        'tiebreak': 0,
      },
    );
    final pairs = <String>{};
    for (final g in regular) {
      if (!pairs.add('${g['aName']}|${g['bName']}')) continue;
      final w = aWin(g) ? 'a' : 'b';
      final lside = aWin(g) ? 'b' : 'a';
      final margin = ((g['${w}Score'] as int) - (g['${lside}Score'] as int));
      rec(s(g['${w}Name']), s(g['${w}Logo']))['wins'] =
          (rec(s(g['${w}Name']), '')['wins'] as int) + 1;
      rec(s(g['${w}Name']), '')['margin'] =
          (rec(s(g['${w}Name']), '')['margin'] as int) + margin;
      rec(s(g['${lside}Name']), s(g['${lside}Logo']))['losses'] =
          (rec(s(g['${lside}Name']), '')['losses'] as int) + 1;
      rec(s(g['${lside}Name']), '')['margin'] =
          (rec(s(g['${lside}Name']), '')['margin'] as int) - margin;
    }
    for (final g in current) {
      final w = aWin(g) ? 'a' : 'b';
      final lside = aWin(g) ? 'b' : 'a';
      if (g['${w}Score'] == 1 && g['${lside}Score'] == 0) {
        rec(s(g['${w}Name']), s(g['${w}Logo']))['tiebreak'] =
            (rec(s(g['${w}Name']), '')['tiebreak'] as int) + 1;
      }
    }
    Map<String, dynamic> makeGroup(String title, Set<String> members) {
      final sorted =
          members
              .map((n) => records[n])
              .whereType<Map<String, dynamic>>()
              .toList()
            ..sort((a, b) {
              for (final k in ['wins', 'margin', 'tiebreak']) {
                final c = (b[k] as int).compareTo(a[k] as int);
                if (c != 0) return c;
              }
              return s(a['name']).compareTo(s(b['name']));
            });
      final rows = <Map<String, dynamic>>[];
      var rank = 0;
      for (var idx = 0; idx < sorted.length; idx++) {
        final r = sorted[idx];
        if (idx == 0 ||
            r['wins'] != sorted[idx - 1]['wins'] ||
            r['margin'] != sorted[idx - 1]['margin'] ||
            r['tiebreak'] != sorted[idx - 1]['tiebreak']) {
          rank = idx + 1;
        }
        rows.add(
          _row('$rank', s(r['name']), [
            '${r['wins']}/${r['losses']}',
            '${r['margin']}',
            '${r['wins']}',
          ], logo: s(r['logo'])),
        );
      }
      return _group(title, ['胜/负', '净胜局', '积分'], rows);
    }

    return {
      'source': '虎扑赛果统计 · $year KPL 年度总决赛擂台赛',
      'groups': [makeGroup('大师组', master), makeGroup('精英组', elite)],
    };
  }

  static Future<Map<String, dynamic>> standings(
    String league,
    String label,
    int dataId,
  ) async {
    if (league == 'nba' || league == 'cba') {
      try {
        return await _hupuBasketballStandings(league);
      } catch (_) {
        if (dataId > 0) return _dongqiudiStandings(dataId);
        rethrow;
      }
    }
    if (dataId > 0) return _dongqiudiStandings(dataId);
    switch (league) {
      case 'nfl':
      case 'mlb':
      case 'ncaa':
        return _espnStandings(league);
      case 'cs2':
        return _cs2Standings();
      case 'tennis':
        return _tennisStandings();
      case 'cuba':
      case 'kog':
        return _computedStandings(league);
      default:
        return _esportsStandings(league, label);
    }
  }

  // ---------- 球员单项榜 ----------
  static Map<String, dynamic> _leader(
    String name,
    List<Map<String, dynamic>> players, {
    String query = '',
  }) => {'name': name, 'query': query, 'players': players};

  static Map<String, dynamic> _playerRow(
    int rank,
    String name,
    String value, {
    String photo = '',
    String team = '',
    String detail = '',
    String playerId = '',
  }) => {
    'rank': rank,
    'name': name,
    'value': value,
    'photo': hdUrl(photo),
    'team': team,
    'detail': detail,
    'playerId': playerId,
  };

  static Future<List<Map<String, dynamic>>> _hupuPlayerLeaders(
    String league,
  ) async {
    final pp = HupuApi.nextData(
      await _publicGet('https://m.hupu.com/$league/player-rank'),
    );
    final out = <Map<String, dynamic>>[];
    for (final e in l(pp['datas']).take(12)) {
      final cat = m(e);
      final name = s(cat['chineseName']).isEmpty
          ? s(cat['engName'])
          : s(cat['chineseName']);
      final list = l(cat['rankInfoList']);
      if (name.isEmpty || list.isEmpty) continue;
      final players = <Map<String, dynamic>>[];
      for (var idx = 0; idx < list.length && idx < 10; idx++) {
        final p = m(list[idx]);
        if (s(p['playerName']).isEmpty) continue;
        final detail = [
          if (s(p['pts']).isNotEmpty) '${s(p['pts'])}分',
          if (s(p['reb']).isNotEmpty) '${s(p['reb'])}板',
          if (s(p['ast']).isNotEmpty) '${s(p['ast'])}助',
        ].join(' · ');
        players.add(
          _playerRow(
            i(p['rank']) == 0 ? idx + 1 : i(p['rank']),
            s(p['playerName']),
            s(p['value']).isEmpty ? '–' : s(p['value']),
            photo: s(p['photo']),
            team: s(p['teamShortName']).isEmpty
                ? s(p['teamName'])
                : s(p['teamShortName']),
            detail: detail,
            playerId: s(p['playerId']),
          ),
        );
      }
      final allUrl = s(cat['allUrl']);
      final query = allUrl.contains('playerRank?')
          ? allUrl.split('playerRank?').last
          : '';
      if (players.isNotEmpty) {
        out.add(_leader(name, players, query: 'hupu:$query'));
      }
    }
    return out;
  }

  static const _footballStats = [
    '射手榜',
    '助攻榜',
    '评分',
    '射门',
    '射正',
    '创造进球机会',
    '关键传球',
    '成功过人',
    '抢断',
    '拦截',
    '解围',
    '争顶成功',
    '扑救',
    '黄牌',
    '红牌',
    '身价',
  ];
  static const _basketballStats = [
    '得分',
    '篮板',
    '助攻',
    '抢断',
    '盖帽',
    '投篮命中率',
    '三分命中率',
    '场均三分命中',
    '罚球命中率',
    '两双',
    '出场时间',
    '失误',
  ];

  static Future<List<Map<String, dynamic>>> _dongqiudiLeaders(int id) async {
    final html = await _publicGet(
      'https://m.dongqiudi.com/stat/$id/rankingTeam',
    );
    final store = _dongqiudiStore(html, id);
    String? indexUrl;
    for (final e in l(m(store['statInfo'])['sub_tabs'])) {
      if (s(m(e)['title']) == '球员榜') indexUrl = s(m(e)['url']);
    }
    if (indexUrl == null || indexUrl.isEmpty) return [];
    final root = m(jsonDecode(await _publicGet(indexUrl)));
    final items = l(m(root['content'])['data']);
    final stats = items.any((e) => s(m(e)['name']) == '射手榜')
        ? _footballStats
        : _basketballStats;
    final out = <Map<String, dynamic>>[];
    for (final e in items) {
      final item = m(e);
      if (!stats.contains(s(item['name'])) || s(item['url']).isEmpty) {
        continue;
      }
      out.add(_leader(s(item['name']), [], query: s(item['url'])));
    }
    out.sort(
      (a, b) =>
          stats.indexOf(s(a['name'])).compareTo(stats.indexOf(s(b['name']))),
    );
    return out;
  }

  static Future<List<Map<String, dynamic>>> playerLeaders(
    String league,
    int dataId,
  ) async {
    if (league == 'nba' ||
        league == 'cba' ||
        league == 'wnba' ||
        league == 'wcba') {
      try {
        final r = await _hupuPlayerLeaders(league);
        if (r.isNotEmpty) return r;
      } catch (_) {}
    }
    if (dataId > 0) return _dongqiudiLeaders(dataId);
    if (league == 'nfl' || league == 'mlb' || league == 'ncaa') {
      return _espnLeaders(league);
    }
    if (league == 'lol' || league == 'lpl' || league == 'lck') {
      final query = league == 'lol' ? '' : '?c=$league';
      final html = await _publicGet(
        'https://leggends.lol/zh/stats/players/$query',
      );
      return _esportsLeaders(html, lol: true);
    }
    if (league == 'pubg') {
      const root = 'https://cn.pubgesports.com/esports';
      final page = await _publicGet(root);
      final tournament = RegExp(r'href="/esports/tournament/([a-z0-9-]+)"')
          .firstMatch(page)
          ?.group(1);
      if (tournament == null) return [];
      final stats = await _publicGet(
        '$root/tournament/$tournament/stats?scope=finals',
      );
      return _esportsLeaders(stats, lol: false);
    }
    return [];
  }

  static List<Map<String, dynamic>> _esportsLeaders(
    String html, {
    required bool lol,
  }) {
    List<List<String>>? found;
    for (final table in _htmlTables(html)) {
      if (lol
          ? (table.contains('KDA') && table.contains('参团率'))
          : (table.contains('选手') && table.contains('伤害'))) {
        found = _tableCells(table)
            .map((cells) => cells.map(_plainHtml).toList())
            .toList();
        break;
      }
    }
    if (found == null) return [];
    final players = found
        .where(
          (r) => lol
              ? (r.length == 12 && int.tryParse(r[0]) != null)
              : (r.length == 6 && int.tryParse(r[2]) != null),
        )
        .toList();
    final specs = lol
        ? [
            ('KDA', 6),
            ('分均伤害', 9),
            ('参团率', 7),
            ('分均补刀', 8),
            ('分均经济', 10),
            ('分均视野', 11),
            ('胜率', 5),
          ]
        : [('淘汰', 3), ('伤害', 4), ('助攻', 5)];
    final out = <Map<String, dynamic>>[];
    for (final (name, col) in specs) {
      double num(String x) =>
          double.tryParse(x.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;
      final sorted = [...players]
        ..sort((a, b) => num(b[col]).compareTo(num(a[col])));
      final rows = <Map<String, dynamic>>[];
      for (var idx = 0; idx < sorted.length && idx < 10; idx++) {
        final r = sorted[idx];
        rows.add(
          _playerRow(
            idx + 1,
            lol ? r[1] : r[0],
            r[col],
            team: lol ? r[2] : r[1],
            detail: lol ? '${r[3]} · ${r[4]} 局' : '${r[2]} 局',
          ),
        );
      }
      if (rows.isNotEmpty) out.add(_leader(name, rows));
    }
    return out;
  }

  static Future<List<Map<String, dynamic>>> _espnLeaders(String league) async {
    final root = m(
      jsonDecode(
        await _publicGet(
          'https://site.api.espn.com/apis/site/v3/sports/${_espnPath(league)}/leaders',
        ),
      ),
    );
    final categories = l(m(root['leaders'])['categories']);
    final specs = league == 'nfl'
        ? [
            ('passingYards', '传球码数', 0),
            ('passingTouchdowns', '传球达阵', 0),
            ('rushingYards', '冲球码数', 0),
            ('rushingTouchdowns', '冲球达阵', 0),
            ('receivingYards', '接球码数', 0),
            ('receivingTouchdowns', '接球达阵', 0),
            ('receptions', '接球次数', 0),
            ('quarterbackRating', '四分卫评分', 1),
            ('totalTackles', '擒抱', 0),
            ('sacks', '擒杀', 1),
            ('interceptions', '抄截', 0),
          ]
        : league == 'mlb'
        ? [
            ('homeRuns', '全垒打', 0),
            ('avg', '打击率', 3),
            ('RBIs', '打点', 0),
            ('hits', '安打', 0),
            ('runs', '得分', 0),
            ('stolenBases', '盗垒', 0),
            ('OPS', 'OPS', 3),
            ('ERA', '防御率', 2),
            ('wins', '胜投', 0),
            ('strikeouts', '三振', 0),
            ('saves', '救援', 0),
            ('WHIP', 'WHIP', 2),
          ]
        : [
            ('pointsPerGame', '得分', 1),
            ('reboundsPerGame', '篮板', 1),
            ('assistsPerGame', '助攻', 1),
            ('stealsPerGame', '抢断', 1),
            ('blocksPerGame', '盖帽', 1),
            ('fieldGoalPercentage', '投篮命中率', 1),
            ('3PointsMadePerGame', '场均三分命中', 1),
            ('doubleDouble', '两双', 0),
            ('minutesPerGame', '出场时间', 1),
          ];
    final out = <Map<String, dynamic>>[];
    for (final (key, name, decimals) in specs) {
      Map<String, dynamic>? cat;
      for (final e in categories) {
        if (s(m(e)['name']) == key) cat = m(e);
      }
      if (cat == null) continue;
      final rows = <Map<String, dynamic>>[];
      final leaders = l(cat['leaders']);
      for (var idx = 0; idx < leaders.length && idx < 10; idx++) {
        final item = m(leaders[idx]);
        final athlete = m(item['athlete']);
        if (s(athlete['displayName']).isEmpty) continue;
        final value = (item['value'] as num?)?.toDouble() ?? 0;
        var text = value.toStringAsFixed(decimals);
        if (key == 'fieldGoalPercentage') text = '$text%';
        rows.add(
          _playerRow(
            idx + 1,
            s(athlete['displayName']),
            text,
            photo: s(m(athlete['headshot'])['href']),
            team: s(m(item['team'])['shortDisplayName']),
          ),
        );
      }
      if (rows.isNotEmpty) out.add(_leader(name, rows));
    }
    return out;
  }

  /// 单项榜前 10（懂球帝 query 为完整 URL，虎扑 query 为 hupu: 前缀参数）
  static Future<List<Map<String, dynamic>>> leaderTop10(String query) async {
    if (query.startsWith('hupu:')) {
      final q = query.substring(5);
      if (q.isEmpty) return [];
      final root = m(
        jsonDecode(
          await _publicGet(
            'https://games.mobileapi.hupu.com/1/8.2.10/basketballapi/playerSingleDimensionSeasonRank?$q',
          ),
        ),
      );
      final list = l(m(root['result'])['rankInfoList']);
      final rows = <Map<String, dynamic>>[];
      for (var idx = 0; idx < list.length && idx < 10; idx++) {
        final p = m(list[idx]);
        if (s(p['playerName']).isEmpty) continue;
        rows.add(
          _playerRow(
            i(p['rank']) == 0 ? idx + 1 : i(p['rank']),
            s(p['playerName']),
            s(p['value']).isEmpty ? '–' : s(p['value']),
            photo: s(p['photo']),
            team: s(p['teamShortName']).isEmpty
                ? s(p['teamName'])
                : s(p['teamShortName']),
            playerId: s(p['playerId']),
          ),
        );
      }
      return rows;
    }
    final root = m(jsonDecode(await _publicGet(query)));
    final rows = <Map<String, dynamic>>[];
    final data = l(m(root['content'])['data']);
    for (var idx = 0; idx < data.length && idx < 10; idx++) {
      final r = m(data[idx]);
      if (s(r['person_name']).isEmpty) continue;
      rows.add(
        _playerRow(
          int.tryParse(s(r['rank'])) ?? idx + 1,
          s(r['person_name']),
          s(r['count']),
          photo: s(r['person_logo']),
          team: s(r['team_name']),
        ),
      );
    }
    return rows;
  }

  // ---------- 球队专区六标签（m.hupu.com/{nba|cba}/team/entry/{teamId}） ----------
  // 队名 -> (league, teamId)，NBA 30 + CBA 20（对齐 Mac TeamZoneService）
  static const teamIds = <String, (String, String)>{
    '火箭': ('nba', '1901000000501311'),
    '勇士': ('nba', '1901000000501331'),
    '骑士': ('nba', '1901000000501288'),
    '马刺': ('nba', '1901000000501317'),
    '湖人': ('nba', '1901000000501323'),
    '凯尔特人': ('nba', '1901000000501263'),
    '雷霆': ('nba', '1901000000501329'),
    '快船': ('nba', '1901000000501333'),
    '森林狼': ('nba', '1901000000501315'),
    '独行侠': ('nba', '1901000000501300'),
    '尼克斯': ('nba', '1901000000501273'),
    '公牛': ('nba', '1901000000501286'),
    '篮网': ('nba', '1901000000501336'),
    '76人': ('nba', '1901000000501281'),
    '爵士': ('nba', '1901000000501320'),
    '步行者': ('nba', '1901000000501292'),
    '开拓者': ('nba', '1901000000501325'),
    '热火': ('nba', '1901000000501267'),
    '太阳': ('nba', '1901000000501327'),
    '灰熊': ('nba', '1901000000501313'),
    '奇才': ('nba', '1901000000501283'),
    '鹈鹕': ('nba', '1901000000501296'),
    '雄鹿': ('nba', '1901000000501294'),
    '国王': ('nba', '1901000000501321'),
    '猛龙': ('nba', '1901000000501298'),
    '掘金': ('nba', '1901000000501301'),
    '老鹰': ('nba', '1901000000501284'),
    '黄蜂': ('nba', '1901000000501334'),
    '活塞': ('nba', '1901000000501290'),
    '魔术': ('nba', '1901000000501279'),
    '广东': ('cba', '1902000003703693'),
    '辽宁': ('cba', '1902000003703827'),
    '新疆': ('cba', '1902000003703794'),
    '上海': ('cba', '1902000003703898'),
    '山东': ('cba', '1902000003703393'),
    '北京': ('cba', '1902000003703741'),
    '北控': ('cba', '1902000003704000'),
    '江苏': ('cba', '1902000003703766'),
    '山西': ('cba', '1902000003703513'),
    '广厦': ('cba', '1902000003703554'),
    '深圳': ('cba', '1902000003703468'),
    '四川': ('cba', '1902000003703643'),
    '福建': ('cba', '1902000003703965'),
    '吉林': ('cba', '1902000003703870'),
    '广州': ('cba', '1902000003703430'),
    '南京': ('cba', '1902000003703922'),
    '浙江': ('cba', '1902000003703242'),
    '青岛': ('cba', '1902000003703612'),
    '天津': ('cba', '1902000003703584'),
    '宁波': ('cba', '896450245704024064'),
  };

  static (String, String)? resolveTeam(String name, String league) {
    final exact = teamIds[name];
    if (exact != null) return exact;
    for (final e in teamIds.entries) {
      if (name.contains(e.key) || e.key.contains(name)) {
        if (league.isEmpty || e.value.$1 == league.toLowerCase()) {
          return e.value;
        }
      }
    }
    return null;
  }


  static Future<Map<String, dynamic>> teamEntry(
    String league,
    String teamId,
  ) async {
    final pp = HupuApi.nextData(
      await _publicGet('https://m.hupu.com/$league/team/entry/$teamId'),
    );
    if (pp.isEmpty) throw Exception('球队数据加载失败');
    final hd = m(pp['headerData']);
    final header = {
      'name': s(hd['name']),
      'fullName': s(hd['full_name']).isEmpty
          ? s(hd['name'])
          : s(hd['full_name']),
      'enName': s(hd['en_name']),
      'arena': s(hd['arena']).trim(),
      'rank': s(hd['rank']),
      'area': s(hd['area']),
      'wins': s(hd['wins']),
      'losses': s(hd['losses']),
      'homeWins': s(hd['homeWins']),
      'homeLosses': s(hd['homeLosses']),
      'awayWins': s(hd['awayWins']),
      'awayLosses': s(hd['awayLosses']),
      'logo': normUrl(s(hd['logoLink'])),
      'followed': s(hd['followedUserNum']),
      'color': s(hd['dayColor']),
    };
    final news = l(pp['newData'])
        .map((e) {
          final o = m(e);
          return Post(
            s(o['tid']),
            s(o['title']).trim(),
            img: normUrl(s(o['img'])),
            replies: i(o['replies']),
            lights: i(o['lights']),
            time: s(o['publishTime']),
          );
        })
        .where((p) => p.tid.isNotEmpty && p.title.isNotEmpty)
        .toList();
    final matches = <MatchItem>[];
    for (final day in l(pp['gameList'])) {
      for (final e in l(m(day)['matchList'])) {
        final o = m(e);
        if (s(o['matchId']).isEmpty) continue;
        final status = s(o['matchStatus']);
        final upcoming =
            status != 'COMPLETED' &&
            status != 'END' &&
            status != 'INPROGRESS' &&
            status != 'LIVING' &&
            status != 'IN_PROGRESS';
        matches.add(
          MatchItem(
            s(o['matchId']),
            s(o['matchStatusChinese']).isEmpty
                ? s(m(o['frontEndMatchStatus'])['desc'])
                : s(o['matchStatusChinese']),
            '${s(o['leagueType']).isEmpty ? league.toUpperCase() : s(o['leagueType'])}${s(o['competitionStageDesc'])}',
            s(o['matchTime']),
            [
              {
                'name': s(o['awayTeamName']),
                'logo': normUrl(s(o['awayTeamLogo'])),
                'score': upcoming ? '' : s(o['awayScore']),
                'memberId': s(o['awayTeamId']),
                'seriesScore': '',
              },
              {
                'name': s(o['homeTeamName']),
                'logo': normUrl(s(o['homeTeamLogo'])),
                'score': upcoming ? '' : s(o['homeScore']),
                'memberId': s(o['homeTeamId']),
                'seriesScore': '',
              },
            ],
            '',
            '',
            '',
            '',
            businessType: 'basketball',
            subBusinessType: 'basketball',
            liveRoomLink: s(o['liveUrl']),
          ),
        );
      }
    }
    final players = l(pp['players'])
        .map((e) {
          final o = m(e);
          return {
            'id': s(o['playerId']),
            'name': s(o['player_name']),
            'avatar': hdUrl(
              s(o['player_header_big']).isEmpty
                  ? s(o['player_header'])
                  : s(o['player_header_big']),
            ),
            'number': s(o['number']),
            'position': s(o['position']),
            'injured': i(o['is_injured']) != 0 ? '1' : '',
            'games': s(o['game_played_start']),
            'mins': s(o['min']).isEmpty ? '–' : s(o['min']),
            'pts': s(o['pts']).isEmpty ? '–' : s(o['pts']),
            'reb': s(o['reb']).isEmpty ? '–' : s(o['reb']),
            'ast': s(o['asts']).isEmpty ? '–' : s(o['asts']),
            'fgp': s(o['fgp']).isEmpty ? '–' : s(o['fgp']),
            'tpp': s(o['tpp']).isEmpty ? '–' : s(o['tpp']),
            'ftp': s(o['ftp']).isEmpty ? '–' : s(o['ftp']),
            'stl': s(o['stl']).isEmpty ? '–' : s(o['stl']),
            'blk': s(o['blk']).isEmpty ? '–' : s(o['blk']),
            'to': s(o['to']).isEmpty ? '–' : s(o['to']),
          };
        })
        .where((p) => p['name']!.isNotEmpty)
        .toList();
    final managers = l(pp['managers'])
        .map((e) {
          final o = m(e);
          return {
            'name': s(o['name']),
            'engName': s(o['eng_name']),
            'category': s(o['category_name']).isEmpty
                ? '教练'
                : s(o['category_name']),
            'photo': hdUrl(s(o['photo'])),
          };
        })
        .where((x) => x['name']!.isNotEmpty)
        .toList();
    List<Map<String, String>> metrics(dynamic arr) => l(arr)
        .map((e) {
          final o = m(e);
          return {
            'name': s(o['cnName']),
            'quota': s(o['quota']).isEmpty ? '–' : s(o['quota']),
            'rank': s(o['rank']),
            'avg': s(o['leagueAvgValue']),
            'max': s(o['leagueMaxValue']),
            'category': s(o['category']).isEmpty ? '其他数据' : s(o['category']),
          };
        })
        .where((x) => x['name']!.isNotEmpty)
        .toList();
    final cur = m(pp['currentData']);
    List<List<String>> matrix(dynamic raw) =>
        l(raw).map((row) => l(row).map(s).toList()).toList();
    final hist = m(pp['historyData']);
    final salaryRaw = m(pp['salaryData']);
    final salary = {
      'date': s(salaryRaw['lastModifyDate']),
      'plates': l(salaryRaw['salaryGeneralViewPlate']).map((e) {
        final o = m(e);
        return {
          'title': s(o['leftTitle']).isEmpty
              ? s(o['title'])
              : s(o['leftTitle']),
          'value': s(o['value']),
          'rank': s(o['allianceRankingNum']),
          'details': l(o['items'])
              .map((x) => {'name': s(m(x)['name']), 'value': s(m(x)['value'])})
              .toList(),
        };
      }).toList(),
      'heads': l(salaryRaw['seasonSalaryHeads']).map(s).toList(),
      'items': l(salaryRaw['items'])
          .map((e) {
            final o = m(e);
            return {
              'id': s(o['playerId']),
              'name': s(o['playerName']),
              'avatar': hdUrl(s(o['playerAvatarUrl'])),
              'age': s(o['age']),
              'cells': l(o['seasonSalaryInfos']).map((c) {
                final cell = m(c);
                return {
                  'salary': s(cell['seasonSalary']).isEmpty
                      ? '–'
                      : s(cell['seasonSalary']),
                  'option': s(cell['salaryOption']),
                  'restricted': s(cell['restrictedType']),
                };
              }).toList(),
            };
          })
          .where((x) => s(x['name']).isNotEmpty)
          .toList(),
    };
    List<Map<String, String>> records(dynamic arr) => l(arr)
        .map((e) {
          final o = m(e);
          return {
            'name': s(o['chineseName']),
            'player': s(o['playerName']),
            'photo': hdUrl(s(o['photo'])),
            'value': s(o['value']),
          };
        })
        .where((x) => x['name']!.isNotEmpty)
        .toList();
    final rawRecords = m(pp['teamRecords']);
    return {
      'header': header,
      'news': news,
      'matches': matches,
      'players': players,
      'managers': managers,
      'season': s(cur['season']),
      'regularStats': metrics(cur['regular']),
      'playoffStats': metrics(cur['playoff']),
      'historyAvgRegular': matrix(m(hist['avg'])['regular']),
      'historyAvgPlayoff': matrix(m(hist['avg'])['playoff']),
      'historySumRegular': matrix(m(hist['sum'])['regular']),
      'historySumPlayoff': matrix(m(hist['sum'])['playoff']),
      'salary': salary,
      'recordsRegular': records(rawRecords['regular']),
      'recordsPlayoff': records(rawRecords['playoff']),
      'honors': l(pp['teamHonor'])
          .map((e) {
            final o = m(e);
            return {
              'title': s(o['cnTeamAwardType']),
              'seasons': l(o['seasonList'])
                  .map(s)
                  .where((x) => x.isNotEmpty)
                  .join('、'),
            };
          })
          .where((x) => x['title']!.isNotEmpty && x['seasons']!.isNotEmpty)
          .toList(),
      'retired': l(pp['playerRetired'])
          .map((e) {
            final o = m(e);
            return {
              'number': s(o['shirt_number']),
              'name': s(o['player_name']),
              'position': s(o['positionZhName']),
              'career': s(o['careertime']),
              'retired': s(o['retiredtime']),
            };
          })
          .where((x) => x['name']!.isNotEmpty)
          .toList(),
    };
  }
}
