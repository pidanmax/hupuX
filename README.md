<div align="center">

<img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/icon.png" width="128" alt="HupuHub 图标">

# HupuHub

**简约、精致、无广告的虎扑第三方客户端**

Android · Windows · macOS · iOS（未签名）—— 一套 Flutter 代码，四平台

![Android](https://img.shields.io/badge/Android-arm64-green)
![Windows](https://img.shields.io/badge/Windows-10%2F11-blue)
![macOS](https://img.shields.io/badge/macOS-Rosetta%20%2F%20arm64%E6%9C%AC%E5%9C%B0%E6%9E%84%E5%BB%BA-black)
![iOS](https://img.shields.io/badge/iOS-未签名-lightgrey)
![Version](https://img.shields.io/badge/version-1.0.66-red)

**[⬇ 下载最新版 v1.0.66（Android / Windows / Mac / iOS）](https://github.com/pidanmax/HupuHub/releases/latest)**

</div>

---

HupuHub 是虎扑的第三方客户端，用 Flutter 一套代码覆盖安卓、Windows、Mac 与 iOS。界面按官方 App 的排版语言重新设计：虎扑红、卡片化、紧凑的信息密度；但去掉了一切广告、营销弹窗与推送骚扰，只保留看球、逛步行街、打分本身。官方能点进去的数据，这里也都能点进去。

## 四个平台

| 平台 | 形态 | 说明 |
|---|---|---|
| **Android** | 悬浮玻璃底栏 | 磨砂/液态玻璃可切换，长按拖动滑到哪切到哪；安装包仅约 17MB，固定签名覆盖升级不丢登录 |
| **Windows** | 宽屏侧边栏 | 多列网格布局，窗口大小/位置记忆，Esc 返回、Ctrl+1–5 切板块 |
| **macOS** | 宽屏侧边栏 / 竖屏底栏 | 窗口大小/位置记忆，⌘1–5 切板块，窗口变窄自动切竖屏；发行版 Mac 包为 x86_64（Apple Silicon 经 Rosetta 运行），本地构建为原生 arm64 |
| **iOS** | 未签名 IPA | 需用 AltStore / SideStore 等工具自签安装，功能与安卓一致 |

桌面端（Windows / Mac）深度适配宽屏：内容居中限宽、帖子流与比赛卡多列网格、侧边栏导航；设置里可自选自动 / 强制横屏 / 强制竖屏，自动模式下窗口宽度低于 760 自动进入竖屏（悬浮底栏），拉宽即回横屏。

## 特色

- **五大板块**：首页 / 发现 / 评分 / 我的 / 设置（搜索入口在顶栏），板块常驻保活，切换零重建、零卡顿
- **无广告**：资讯流广告角标自动过滤，没有开屏、没有信息流广告、没有营销推送
- **赛程智能显示**：首页赛程条当天有比赛显示当天、没有显示下一个比赛日，带日期与开赛时间；评分页优先当天、没有显示上一个比赛日；赛程页可看全部过去与未来比赛，打开定位当天；直播比分 30 秒自动刷新，比赛详情带文字直播
- **赛程与评分补全**：NBA / CBA / 足球 / 电竞（LOL、LPL、LCK、KPL、VALORANT、CS2、PUBG）全量赛程；篮球比赛战报 / 虎扑评分 / 统计 / 讨论 / 直播、电竞虎扑评分 / 讨论，比分牌固定只滑内容，球员五星打分、评分评论、点亮
- **球员页按官方标准**：数据 / 投篮 / 生涯 / 比赛 / 动态 / 资料六分区，高清球员照片，逐场可点进详情，赛季可切换，投篮热图 14 分区
- **社区完整**：发现页我的关注 + 全部专区，专区最新回复 / 最新发布 / 24 小时榜 / 精华四分类；发帖（文字 / 图片 / 视频）、带图回复、楼中楼、虎扑经典表情、收藏分组、浏览历史、网友个人中心
- **移动手感**：悬浮玻璃底栏长按拖动、上滑隐藏停下显现；帖子玻璃回复栏带评论 / 点赞 / 收藏 / 分享；左右滑频道顶栏同步跟随、整条下划线丝滑滑动
- **隐私设置**：主页 / 帖子回复 / 关注粉丝可见性、私信权限、隐身模式等（本地保存），无个性化推荐与个性化广告开关
- **字体与主题**：多档字号全页面生效，深色模式可读性优化

## 截图

### macOS 版（宽屏）

<table>
  <tr>
    <td align="center"><img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/screenshots/mac-home.jpg" width="560" alt="Mac 首页"><br><b>首页</b><br>侧边栏、赛程条与双列资讯</td>
    <td align="center"><img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/screenshots/mac-discover.jpg" width="560" alt="Mac 发现"><br><b>发现</b><br>我的关注与全部专区网格</td>
  </tr>
  <tr>
    <td align="center"><img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/screenshots/mac-score.jpg" width="560" alt="Mac 评分"><br><b>评分</b><br>全量赛程与虎扑评分</td>
    <td align="center"><img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/screenshots/mac-player.jpg" width="560" alt="Mac 球员页"><br><b>球员页</b><br>高清照片与六分区数据</td>
  </tr>
</table>

### macOS 版（竖屏）

窗口拉窄自动切竖屏，悬浮玻璃底栏与手机一致。

<table>
  <tr>
    <td align="center"><img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/screenshots/mac-home-portrait.jpg" width="320" alt="Mac 竖屏首页"><br><b>竖屏首页</b><br>赛程条与频道资讯</td>
    <td align="center"><img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/screenshots/mac-discover-portrait.jpg" width="320" alt="Mac 竖屏发现"><br><b>竖屏发现</b><br>专区网格与玻璃底栏</td>
  </tr>
</table>

### Android 版

悬浮磨砂/液态玻璃底栏、左右滑跟手切频道、赛程当天/下个比赛日智能显示，深色模式同步优化。

<table>
  <tr>
    <td align="center"><img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/screenshots/android-home.jpg" width="260" alt="安卓首页"><br><b>首页</b><br>赛程条与频道资讯</td>
    <td align="center"><img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/screenshots/android-discover.jpg" width="260" alt="安卓发现"><br><b>发现</b><br>我的关注与全部专区</td>
    <td align="center"><img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/screenshots/android-score.jpg" width="260" alt="安卓评分"><br><b>评分</b><br>全量赛程与虎扑评分</td>
  </tr>
  <tr>
    <td align="center"><img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/screenshots/android-match.jpg" width="260" alt="安卓比赛详情"><br><b>比赛详情</b><br>比分牌与球员评分</td>
    <td align="center"><img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/screenshots/android-player.jpg" width="260" alt="安卓球员页"><br><b>球员页</b><br>高清照片与六分区数据</td>
    <td align="center"><img src="https://raw.githubusercontent.com/pidanmax/HupuHub/macos-swift/docs/screenshots/android-home-dark.jpg" width="260" alt="安卓深色模式"><br><b>深色模式</b><br>玻璃底栏与可读性优化</td>
  </tr>
</table>

## 下载安装

前往 [Releases](https://github.com/pidanmax/HupuHub/releases/latest) 下载最新发行版 **v1.0.66**（四端齐发，与源码版本一致）：

- **Android**：下载 `.apk` 直接安装（arm64，约 17MB）。v1.0.66 起更换签名密钥，从旧版升级须先卸载旧版再安装（登录与收藏会清），之后版本直接覆盖升级
- **Windows**：下载 Windows 压缩包，解压后运行 `hupuhub.exe`；如提示缺少运行库，安装微软 [VC++ 2015–2022 x64 运行库](https://aka.ms/vs/17/release/vc_redist.x64.exe)
- **macOS**：下载 Mac 压缩包，解压后拖入「应用程序」。发行版为 x86_64 包，Apple Silicon 经 Rosetta 运行；ad-hoc 签名，首次打开如被拦截：右键 App → 打开。想要原生 arm64 可按下方步骤本地构建
- **iOS（未签名）**：下载未签名 `.ipa`，用 AltStore / SideStore / 爱思助手等工具自签安装；免费账号签名 7 天有效，需定期续签

登录方式：网页登录自动抓取 Cookie，或粘贴 Cookie 登录；登录信息本地持久保存，升级不丢失。

## 自行构建

需要 Flutter SDK（stable）：

```bash
git clone https://github.com/pidanmax/HupuHub.git
cd HupuHub/flutter_app
flutter build apk --release --target-platform android-arm64   # Android
flutter build windows --release                               # Windows
flutter build macos --release                                 # macOS
flutter build ios --release --no-codesign                     # iOS 未签名
```

默认分支 `main` 与开发分支 `macos-swift` 源码版本一致（均为 v1.0.66）；GitHub Actions 云构建 workflow 位于开发分支 `macos-swift`，发行版安装包即由云构建产出。

## 免责声明

- 本项目为个人学习用途的第三方客户端，与虎扑官方无关，非官方出品
- 数据来源于虎扑公开页面，请勿用于商业目的
- 使用本软件产生的账号风险（限流、风控等）由使用者自行承担
- 如虎扑官方认为本项目侵犯其权益，请联系删除
