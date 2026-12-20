# 狼人杀 · 面杀版（Flutter / Android）

给线下面对面面杀用的手机应用：**每人一部手机**，玩家手机只当**身份牌**，上帝手机是**提词台 + 氛围音效控制器**。

这是网页版 [狼人杀 · 面杀版](https://jing-wui.github.io/Games/werewolf/) 的 Flutter 客户端版本，Android 先行。两者共用同一套房间协议与中转服务，可以混着用：Flutter 上帝开房后，网页玩家扫码入座，Flutter 玩家直接输入 4 位房间号入座。

## 截图

| 首页 | 上帝端 · 大厅 | 上帝端 · 提词台 |
| --- | --- | --- |
| ![首页](docs/screenshots/landing.jpg) | ![大厅](docs/screenshots/host_lobby.jpg) | ![提词台](docs/screenshots/host_play.jpg) |

| 全部卡牌 | 玩家端 · 身份牌 |
| --- | --- |
| ![全部卡牌](docs/screenshots/host_cards.jpg) | ![身份牌](docs/screenshots/player_card.jpg) |

## 功能

### 上帝端

- 创建房间后展示二维码与 4 位房间号，实时显示已入座玩家与当前板子。
- 2–12 人自动匹配板子；也可以在「设置」里切手动板子逐角色加减，实时校验人数与阵营。
- 一屏一句的提词台：`天黑请闭眼 → 狼人 / 白狼王 → 预言家 → 女巫 → 守卫 → 天亮了 → 请发言 → 请投票`。默认上帝自己念完点「下一步」；需要时点「播报」由克隆音色代念，不会自动跳句。
- 底部固定氛围栏：`狼嚎`（一次性叠加）、`夜晚`（循环）、`白天`（循环）、`静音`；进入夜晚 / 天亮自动切换对应环境音，播报时环境音自动压低。
- 「更多」：全场身份、全部卡牌与角色介绍、重新发牌、狼人 / 好人胜利、重置房间；结算页支持「下一局」保留座位直接连玩。
- 提词切换本地立即生效，后台自动同步房间状态；弱网自动退避并补发。

### 玩家端

- 输入 4 位房间号入座，默认带随机昵称（内置 259 个祝福 / 狼人杀 / 留学 / 上岸等主题昵称），点「换一个」重新随机，撞名自动换名重试。
- 发牌后身份牌自动翻开 3 秒展示角色名、卡面与角色介绍，随后盖回；之后轻触卡牌可随时翻看 / 盖回。
- 卡牌翻开时同步显示上帝当前提词，结算时显示胜负；身份牌页保持屏幕常亮。
- 本地保存入座凭证，退出重进自动重连；下一局 / 重新发牌会自动重新亮牌。

### 视觉与资源

- 纯黑底 + 黑 / 白 / 中性灰，无金色、无彩色强调、无 emoji；主按钮白底黑字，卡片无外框。
- 卡牌素材经过裁边处理：自动识别卡框并裁掉原图四周黑边，保留圆角透明通道，各角色按真实卡面宽高比展示，不再出现丑陋的黑色边框。
- 应用图标为正面、对称、直线折面几何狼头，含自适应图标、单色主题图标与启动页 `splash_logo`。

## 技术栈

- Flutter 3.47 / Dart 3.13（Material 3，仅竖屏）
- `http`（房间状态轮询与动作上报）、`shared_preferences`（本地凭证）、`qr_flutter`（入座二维码）
- `audioplayers`（旁白 / 音效 / 环境音）、`wakelock_plus`（身份牌常亮）
- 中转 API：`https://werewolf-relay-xskskkyfad.cn-hangzhou.fcapp.run`
- 玩家二维码指向网页版：`https://jing-wui.github.io/Games/werewolf/play.html?room=<roomId>`

## 开发与构建

环境要求：Flutter 3.47+、Dart 3.13+、Android SDK（Java 21）。

```bash
flutter pub get
flutter run                 # 连接安卓设备 / 模拟器调试
flutter analyze             # 静态检查
flutter test                # 单元与 Widget 测试
flutter build apk --debug   # 调试包
flutter build apk --release # 发布包
```

> 注意：如果项目位于 `H:` 盘而 Pub Cache 在 `C:` 盘，需要保留 `android/gradle.properties` 中关闭 Kotlin 增量编译的两行配置（`kotlin.incremental=false` 等），否则会出现跨盘相对路径报错。

## 目录结构

```text
lib/
├─ main.dart                  入口、竖屏锁定、系统栏样式
├─ config.dart                API / 站点地址、轮询与亮牌时长、音量
├─ theme.dart                 纯黑白灰主题与通用弹窗 / Toast 样式
├─ data/nicknames.dart        259 个随机昵称
├─ models/
│  ├─ role.dart               7 个角色、板子预设、卡面宽高比、提词脚本
│  └─ room.dart               房间与玩家状态模型
├─ services/
│  ├─ api.dart                中转 API 封装
│  ├─ storage.dart            上帝 / 玩家本地凭证
│  └─ audio_service.dart      旁白、音效、环境音与 duck 逻辑
└─ ui/
   ├─ landing_page.dart       首页
   ├─ host_page.dart          上帝端：创建 / 大厅 / 设置 / 提词台 / 结算
   ├─ player_page.dart        玩家端：入座 / 等待 / 身份牌
   └─ widgets.dart            通用组件
assets/
├─ branding/                  Logo 母版、透明标识与 SVG
├─ cards/                     裁边圆角后的角色卡面与卡背
└─ audio/{narrator,sfx}/      克隆音色旁白 32 条与音效 8 条
tool/
├─ make_icon.py               精修几何狼头并生成 Android 各密度图标
└─ make_cards.py              自动裁掉卡牌黑边并生成圆角透明 WebP
```

## 自动板子（2–12 人）

| 人数 | 配置 |
|---:|---|
| 2 | 1 狼人 · 1 平民 |
| 3 | 1 狼人 · 1 预言家 · 1 平民 |
| 4 | 1 狼人 · 1 预言家 · 2 平民 |
| 5 | 2 狼人 · 1 预言家 · 2 平民 |
| 6 | 2 狼人 · 1 预言家 · 1 女巫 · 2 平民 |
| 7 | 2 狼人 · 1 预言家 · 1 女巫 · 1 猎人 · 2 平民 |
| 8 | 3 狼人 · 1 预言家 · 1 女巫 · 3 平民 |
| 9 | 3 狼人 · 1 预言家 · 1 女巫 · 1 猎人 · 3 平民 |
| 10 | 3 狼人 · 1 预言家 · 1 女巫 · 1 猎人 · 1 守卫 · 3 平民 |
| 11 | 3 狼人 · 1 预言家 · 1 女巫 · 1 猎人 · 1 守卫 · 4 平民 |
| 12 | 4 狼人 · 1 预言家 · 1 女巫 · 1 猎人 · 1 守卫 · 4 平民 |

可用角色：狼人、白狼王、预言家、女巫、猎人、守卫、平民。手动板子约束：至少 1 狼、至少 1 平民、总数等于当前人数。

## 范围说明

- 本应用只做**提词 + 身份牌 + 音效**，不做警长、发言倒计时、手机投票、出局标记与座位记录；流程节奏完全由现场上帝掌控。
- 目前仅提供 Android 端；Flutter 工程未针对 iOS 做配置。
- 上帝端二维码仍指向网页版玩家端（方便未安装 App 的玩家扫码即玩）；Flutter 玩家端在当前版本通过输入 4 位房间号入座。